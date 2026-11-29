import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

import '../config/app_endpoints.dart';

import 'maplibre_map_mobile.dart'
    if (dart.library.html) 'maplibre_map_web.dart'
    as platform;

const String maplibreStyleAssetPath = 'lib/assets/maplibre/map_style.json';
const String maplibreJsAssetPath = 'lib/assets/maplibre/maplibre-gl.js';
const String maplibreCssAssetPath = 'lib/assets/maplibre/maplibre-gl.css';
const String maplibreVersion = AppEndpoints.maplibreVersion;
const String maplibreCdnBase = AppEndpoints.maplibreCdnUnpkg;
const double maplibreMinZoom = 4;
const double maplibreMaxZoom = 18;

/// 把 map_style.json 中的占位符替换为 AppEndpoints 里的真实地址。
/// 瓦片 / 矢量切片 URL 集中在 git 忽略的 app_endpoints.dart 中。
String resolveMapStyle(String rawStyleJson) {
  var out = rawStyleJson;
  final amapTiles = AppEndpoints.amapRasterTiles;
  for (var i = 0; i < amapTiles.length && i < 4; i++) {
    out = out.replaceAll('__AMAP_TILE_${i}__', amapTiles[i]);
  }
  out = out.replaceAll('__RAILWAY_VECTOR_TILE__', AppEndpoints.railwayVectorTile);
  return out;
}

const String kMapControllerJs = r'''
window.createMapController = function(map, viewType) {
  var markers = [];
  var trainMarkers = {};
  var trainLabelBuildToken = 0;
  var trainLayoutBound = false;
  var trainLayoutRaf = null;
  var polylineCount = 0;
  var hasGesture = false;
  var ready = false;
  var pendingOps = [];
  function onReady(cb) {
    if (ready) cb();
    else pendingOps.push(cb);
  }

  function flushPending() {
    ready = true;
    var ops = pendingOps.slice();
    pendingOps = [];
    ops.forEach(function(op) { try { op(); } catch(e) { console.error(e); } });
  }

  function sendEvent(type, data) {
    var payload = JSON.stringify({ viewId: viewType, type: type, data: data || {} });
    if (window.flutterMapEvent && window.flutterMapEvent.postMessage) {
      window.flutterMapEvent.postMessage(payload);
    }
    if (window.__mapEventCallbacks && window.__mapEventCallbacks[viewType]) {
      window.__mapEventCallbacks[viewType](payload);
    }
  }

  function mapState() {
    var c = map.getCenter();
    var b = map.getBounds();
    return {
      zoom: map.getZoom(),
      lat: c.lat,
      lng: c.lng,
      bounds: {
        west: b.getWest(), south: b.getSouth(),
        east: b.getEast(), north: b.getNorth()
      }
    };
  }

  function announceReady() {
    if (ready) return;
    flushPending();
    sendEvent('ready', mapState());
  }

  map.on('styledata', announceReady);
  map.on('load', announceReady);

  map.on('dragstart', function() { hasGesture = true; });
  map.on('zoomstart', function() { hasGesture = true; });
  map.on('pitchstart', function() { hasGesture = true; });

  var clickSerial = 0;
  var touchGesture = null;
  var touchTapTimer = null;
  map.on('click', function(e) {
    clickSerial++;
    if (touchTapTimer) {
      clearTimeout(touchTapTimer);
      touchTapTimer = null;
    }
    sendEvent('tap', { lat: e.lngLat.lat, lng: e.lngLat.lng });
  });

  var canvas = map.getCanvas();
  canvas.addEventListener('touchstart', function(e) {
    if (e.touches.length !== 1) {
      touchGesture = null;
      return;
    }
    var touch = e.touches[0];
    var rect = canvas.getBoundingClientRect();
    touchGesture = {
      x: touch.clientX - rect.left,
      y: touch.clientY - rect.top,
      startedAt: Date.now(),
      clickSerial: clickSerial,
      moved: false,
      multiTouch: false
    };
  }, { passive: true });
  canvas.addEventListener('touchmove', function(e) {
    if (!touchGesture) return;
    if (e.touches.length > 1) {
      touchGesture.multiTouch = true;
      return;
    }
    var touch = e.touches[0];
    var rect = canvas.getBoundingClientRect();
    var dx = touch.clientX - rect.left - touchGesture.x;
    var dy = touch.clientY - rect.top - touchGesture.y;
    if (dx * dx + dy * dy > 144) touchGesture.moved = true;
  }, { passive: true });
  canvas.addEventListener('touchend', function(e) {
    if (!touchGesture) return;
    if (e.touches.length > 0 || e.changedTouches.length !== 1) {
      touchGesture.multiTouch = true;
      return;
    }
    var gesture = touchGesture;
    touchGesture = null;
    if (gesture.moved || gesture.multiTouch || Date.now() - gesture.startedAt > 600) return;

    if (touchTapTimer) clearTimeout(touchTapTimer);
    touchTapTimer = setTimeout(function() {
      touchTapTimer = null;
      if (clickSerial !== gesture.clickSerial) return;
      var lngLat = map.unproject([gesture.x, gesture.y]);
      sendEvent('tap', { lat: lngLat.lat, lng: lngLat.lng });
    }, 200);
  }, { passive: true });
  canvas.addEventListener('touchcancel', function() {
    touchGesture = null;
    if (touchTapTimer) {
      clearTimeout(touchTapTimer);
      touchTapTimer = null;
    }
  }, { passive: true });

  map.on('moveend', function() {
    var payload = mapState();
    payload.hasGesture = hasGesture;
    sendEvent('move', payload);
    hasGesture = false;
  });

  function clearMarkers() {
    markers.forEach(function(m) { m.remove(); });
    markers = [];
    var layerId = 'markers-circle-' + viewType;
    var srcId = 'markers-src-' + viewType;
    if (map.getLayer(layerId)) map.removeLayer(layerId);
    if (map.getSource(srcId)) map.removeSource(srcId);
  }

  function fillTrainLabel(label, lines) {
    label.innerHTML = '';
    lines.forEach(function(text, i) {
      var row = document.createElement('div');
      row.textContent = text;
      row.style.cssText = i === 0
        ? 'font:600 11px sans-serif;'
        : 'font:10px sans-serif;color:#d9d9d9;';
      label.appendChild(row);
    });
  }

  function measureTrainLabel(item) {
    item.labelW = item.label.offsetWidth;
    item.labelH = item.label.offsetHeight;
  }

  function scheduleTrainLabelLayout() {
    if (trainLayoutRaf !== null) return;
    trainLayoutRaf = requestAnimationFrame(function() {
      trainLayoutRaf = null;
      layoutTrainLabels();
    });
  }

  function overlapArea(a, b) {
    var w = Math.min(a.r, b.r) - Math.max(a.l, b.l);
    var h = Math.min(a.b, b.b) - Math.max(a.t, b.t);
    return (w > 0 && h > 0) ? w * h : 0;
  }

  // 屏幕空间避让：文字互相重叠时换方向摆放（右/左/上/下），而不是隐藏车次
  function layoutTrainLabels() {
    if (!map) return;
    var uids = Object.keys(trainMarkers);
    if (uids.length === 0) return;

    var items = uids.map(function(uid) {
      var it = trainMarkers[uid];
      var p = map.project(it.marker.getLngLat());
      return { uid: uid, it: it, x: p.x, y: p.y };
    });

    items.sort(function(a, b) {
      var ha = a.it.highlighted ? 0 : 1;
      var hb = b.it.highlighted ? 0 : 1;
      if (ha !== hb) return ha - hb;
      var la = (a.it.level === undefined || a.it.level === null) ? 99 : a.it.level;
      var lb = (b.it.level === undefined || b.it.level === null) ? 99 : b.it.level;
      if (la !== lb) return la - lb;
      if (a.y !== b.y) return a.y - b.y;
      return a.uid < b.uid ? -1 : (a.uid > b.uid ? 1 : 0);
    });

    var canvas = map.getCanvas();
    var vw = canvas.clientWidth || 0;
    var vh = canvas.clientHeight || 0;

    // 统一测量：所有文字写入后只触发一次重排，避免手机上逐条测量造成卡顿
    items.forEach(function(q) {
      if (q.it.needsMeasure || !q.it.labelW) {
        measureTrainLabel(q.it);
        q.it.needsMeasure = false;
      }
    });

    // 先占住所有定位圆点，避免文字盖住别的车
    var placed = [];
    items.forEach(function(q) {
      placed.push({ l: q.x - 6, t: q.y - 6, r: q.x + 6, b: q.y + 6 });
    });

    items.forEach(function(q) {
      var it = q.it;
      if (!it.labelW) measureTrainLabel(it);
      var w = it.labelW || 40;
      var h = it.labelH || 18;
      var offsets = [
        [12, -h / 2],
        [-w - 12, -h / 2],
        [12, -h - 10],
        [12, 10],
        [-w - 12, -h - 10],
        [-w - 12, 10],
        [12, -h - 34],
        [12, 34]
      ];

      var order = [];
      if (it.placement !== undefined && it.placement !== null) {
        order.push(it.placement);
      }
      for (var i = 0; i < offsets.length; i++) {
        if (order.indexOf(i) < 0) order.push(i);
      }

      var best = order[0];
      var bestScore = Infinity;
      for (var oi = 0; oi < order.length; oi++) {
        var idx = order[oi];
        var dx = offsets[idx][0];
        var dy = offsets[idx][1];
        var rect = {
          l: q.x + dx - 1,
          t: q.y + dy - 1,
          r: q.x + dx + w + 1,
          b: q.y + dy + h + 1
        };
        var score = 0;
        for (var j = 0; j < placed.length; j++) {
          score += overlapArea(rect, placed[j]);
          if (score >= bestScore) break;
        }
        if (vw > 0 && vh > 0) {
          score += (Math.max(0, -rect.l) + Math.max(0, rect.r - vw)) * h;
          score += (Math.max(0, -rect.t) + Math.max(0, rect.b - vh)) * w;
        }
        if (score < bestScore) {
          bestScore = score;
          best = idx;
        }
        if (score === 0) break;
      }

      it.placement = best;
      var off = offsets[best];
      it.label.style.transform = 'translate(' + (off[0] + 4.5) + 'px,' +
        (off[1] + 4.5) + 'px)';
      placed.push({
        l: q.x + off[0] - 1,
        t: q.y + off[1] - 1,
        r: q.x + off[0] + w + 1,
        b: q.y + off[1] + h + 1
      });
    });
  }

  function clearTrainMarkers() {
    trainLabelBuildToken++;
    if (trainLayoutRaf !== null) {
      cancelAnimationFrame(trainLayoutRaf);
      trainLayoutRaf = null;
    }
    Object.keys(trainMarkers).forEach(function(uid) {
      trainMarkers[uid].marker.remove();
    });
    trainMarkers = {};
  }

  function clearPolylines() {
    for (var i = 0; i < polylineCount; i++) {
      var sid = 'poly-' + viewType + '-' + i;
      var lid = 'poly-line-' + viewType + '-' + i;
      if (map.getLayer(lid)) map.removeLayer(lid);
      if (map.getSource(sid)) map.removeSource(sid);
    }
    polylineCount = 0;
  }

  function clearCircles() {
    var fillId = 'circles-fill-' + viewType;
    var strokeId = 'circles-stroke-' + viewType;
    var srcId = 'circles-src-' + viewType;
    if (map.getLayer(fillId)) map.removeLayer(fillId);
    if (map.getLayer(strokeId)) map.removeLayer(strokeId);
    if (map.getSource(srcId)) map.removeSource(srcId);
  }

  function clearStationLabels() {
    var dotId = 'station-dot-' + viewType;
    var labelId = 'station-label-' + viewType;
    var srcId = 'station-src-' + viewType;
    if (map.getLayer(labelId)) map.removeLayer(labelId);
    if (map.getLayer(dotId)) map.removeLayer(dotId);
    if (map.getSource(srcId)) map.removeSource(srcId);
  }

  function makeCirclePolygon(lat, lng, radiusMeters, segments) {
    segments = segments || 64;
    var coords = [];
    var latRad = lat * Math.PI / 180;
    for (var i = 0; i <= segments; i++) {
      var angle = (i / segments) * 2 * Math.PI;
      var dLat = (radiusMeters / 111320) * Math.cos(angle);
      var dLng = (radiusMeters / (111320 * Math.cos(latRad))) * Math.sin(angle);
      coords.push([lng + dLng, lat + dLat]);
    }
    return { type: 'Polygon', coordinates: [coords] };
  }

  var railwayScheme = 'standard';
  var railOriginalColors = null;

  function railLineLayers() {
    var style = map.getStyle();
    if (!style || !style.layers) return [];
    return style.layers.filter(function(l) {
      return l.type === 'line' && /^rw-.+-(under|ground|over)$/.test(l.id);
    });
  }

  // OpenRailwayMap 最高速度配色（10 km/h 一档的颜色梯度）
  function speedColorExpression() {
    return ['case',
      ['has', 'maxspeed'],
      ['step', ['to-number', ['get', 'maxspeed'], -1],
        '#808080',
        0, '#0100CB',
        11, '#001ECB',
        21, '#003DCB',
        31, '#005BCB',
        41, '#007ACB',
        51, '#0098CB',
        61, '#00B7CB',
        71, '#00CBC1',
        81, '#00CBA2',
        91, '#00CB84',
        101, '#00CB66',
        111, '#00CB47',
        121, '#00CB29',
        131, '#00CB0A',
        141, '#14CB00',
        151, '#33CB00',
        161, '#51CB00',
        171, '#70CB00',
        181, '#8ECB00',
        191, '#ADCB00',
        201, '#CBCB00',
        211, '#CBAD00',
        221, '#CB8E00',
        231, '#CB7000',
        241, '#CB5100',
        251, '#CB3300',
        261, '#CB1400',
        271, '#CB0007',
        281, '#CB0025',
        291, '#CB0044',
        301, '#CB0062',
        321, '#CB0081',
        341, '#CB009F',
        361, '#CB00BD',
        381, '#BA00CB'
      ],
      '#808080'
    ];
  }

  // OpenRailwayMap 电气化配色：按电流制式与电压区分
  function electrificationColorExpression() {
    var freq = ['to-number', ['get', 'frequency'], 0];
    var volt = ['to-number', ['get', 'voltage'], 0];
    return ['case',
      ['!', ['has', 'electrified']], '#808080',
      ['==', ['get', 'electrified'], 'no'], '#000000',
      ['==', ['get', 'electrified'], 'rail'], '#797979',
      ['!', ['has', 'voltage']], '#808080',
      ['!', ['has', 'frequency']], '#808080',
      ['==', freq, 0],
      ['case',
        ['<', volt, 750], '#FF79B8',
        ['==', volt, 750], '#F930FF',
        ['<', volt, 1000], '#D033FF',
        ['==', volt, 1000], '#5C1CCB',
        ['<', volt, 1500], '#007ACB',
        ['==', volt, 1500], '#0098CB',
        ['<', volt, 3000], '#00B7CB',
        ['==', volt, 3000], '#0000FF',
        '#1969FF'
      ],
      ['case',
        ['<', volt, 15000], '#97FF2F',
        ['<', volt, 25000], '#F1F100',
        ['all', ['==', volt, 25000], ['==', freq, 50]], '#FF0000',
        ['all', ['==', volt, 25000], ['==', freq, 60]], '#C00000',
        '#FF9F19'
      ]
    ];
  }

  function applyRailwayScheme(scheme) {
    var layers = railLineLayers();
    if (layers.length === 0) return;
    if (railOriginalColors === null) {
      railOriginalColors = {};
      layers.forEach(function(l) {
        railOriginalColors[l.id] = map.getPaintProperty(l.id, 'line-color');
      });
    }

    var casings = ['rw-casing-main', 'rw-casing', 'rw-hs-casing',
      'rw-bridge-casing', 'rw-tunnel-base'];
    casings.forEach(function(id) {
      if (map.getLayer(id)) {
        map.setLayoutProperty(id, 'visibility',
          scheme === 'standard' ? 'visible' : 'none');
      }
    });

    layers.forEach(function(l) {
      if (scheme === 'speed') {
        map.setPaintProperty(l.id, 'line-color', speedColorExpression());
      } else if (scheme === 'electrified') {
        map.setPaintProperty(l.id, 'line-color',
          electrificationColorExpression());
      } else {
        map.setPaintProperty(l.id, 'line-color', railOriginalColors[l.id]);
      }
    });
  }

  // 全部列车用 WebGL 圆点渲染，只有少量车次用 DOM 气泡，避免手机上几百个
  // DOM Marker 拖垮 WebView
  function updateTrainDots(list) {
    if (!map.getSource('tfm-trains')) {
      map.addSource('tfm-trains', {
        type: 'geojson',
        data: { type: 'FeatureCollection', features: [] }
      });
      map.addLayer({
        id: 'tfm-trains-dots',
        type: 'circle',
        source: 'tfm-trains',
        paint: {
          'circle-radius': ['interpolate', ['linear'], ['zoom'], 8, 3.2, 12, 4.8],
          'circle-color': ['get', 'color'],
          'circle-stroke-width': 1.2,
          'circle-stroke-color': '#ffffff'
        }
      });
      map.on('click', 'tfm-trains-dots', function(e) {
        var f = e.features && e.features[0];
        if (f && f.properties && f.properties.uid) {
          sendEvent('trainClick', { uid: f.properties.uid });
        }
      });
      map.on('mouseenter', 'tfm-trains-dots', function() {
        map.getCanvas().style.cursor = 'pointer';
      });
      map.on('mouseleave', 'tfm-trains-dots', function() {
        map.getCanvas().style.cursor = '';
      });
    }

    var features = [];
    list.forEach(function(t) {
      // 只有拿到标注文字的车才配 DOM 气泡，但圆点必须每趟车都画
      if (!t || typeof t.lat !== 'number' || typeof t.lng !== 'number') return;
      features.push({
        type: 'Feature',
        properties: { uid: t.uid, color: t.color || '#8fa3c8' },
        geometry: { type: 'Point', coordinates: [t.lng, t.lat] }
      });
    });
    map.getSource('tfm-trains').setData({
      type: 'FeatureCollection', features: features
    });
  }

  return {
    moveTo: function(lat, lng, zoom) {
      map.jumpTo({ center: [lng, lat], zoom: zoom });
    },
    getZoom: function() {
      return map.getZoom();
    },
    getCenter: function() {
      var c = map.getCenter();
      return { lat: c.lat, lng: c.lng };
    },
    setMarkers: function(json) {
      onReady(function() {
        clearMarkers();
        var list = JSON.parse(json);
        // 分离普通 marker（用 circle 层）和"我的位置" marker（用 DOM marker）
        var dotMarkers = [];
        list.forEach(function(m, i) {
          if (m.isMyLocation) {
            // 我的位置 marker: DOM 方式，同心圆样式
            var el = document.createElement('div');
            el.style.cssText = 'width:' + m.size + 'px;height:' + m.size + 'px;position:relative;';
            var ring1 = document.createElement('div');
            ring1.style.cssText = 'position:absolute;top:0;left:0;width:100%;height:100%;border-radius:50%;border:3px solid ' + m.color + ';background:transparent;box-sizing:border-box;';
            el.appendChild(ring1);
            var ring2 = document.createElement('div');
            ring2.style.cssText = 'position:absolute;top:25%;left:25%;width:50%;height:50%;border-radius:50%;border:2px solid ' + m.color + ';background:transparent;box-sizing:border-box;opacity:0.8;';
            el.appendChild(ring2);
            var dot = document.createElement('div');
            dot.style.cssText = 'position:absolute;top:50%;left:50%;width:28%;height:28%;border-radius:50%;background:' + m.color + ';border:2px solid #fff;box-shadow:0 1px 4px rgba(0,0,0,0.4);transform:translate(-50%,-50%);';
            el.appendChild(dot);
            var marker = new maplibregl.Marker(el).setLngLat([m.lng, m.lat]).addTo(map);
            markers.push(marker);
          } else {
            dotMarkers.push(m);
          }
        });
        // 普通 marker: GeoJSON circle 层（更可靠）
        if (dotMarkers.length > 0) {
          var features = dotMarkers.map(function(m, i) {
            return {
              type: 'Feature',
              geometry: { type: 'Point', coordinates: [m.lng, m.lat] },
              properties: { color: m.color, size: m.size, index: i, hasClick: m.hasClick ? 1 : 0, id: m.id || '' }
            };
          });
          var srcId = 'markers-src-' + viewType;
          var layerId = 'markers-circle-' + viewType;
          map.addSource(srcId, {
            type: 'geojson',
            data: { type: 'FeatureCollection', features: features }
          });
          map.addLayer({
            id: layerId,
            type: 'circle',
            source: srcId,
            paint: {
              'circle-radius': ['interpolate', ['linear'], ['zoom'],
                8, ['/', ['get', 'size'], 4],
                15, ['/', ['get', 'size'], 2]
              ],
              'circle-color': ['get', 'color'],
              'circle-stroke-color': '#ffffff',
              'circle-stroke-width': 2
            }
          });
          // marker 点击事件
          map.on('click', layerId, function(e) {
            if (e.features && e.features.length > 0) {
              var props = e.features[0].properties;
              if (props.hasClick === 1) {
                sendEvent('markerClick', { id: props.id });
              }
            }
          });
          map.on('mouseenter', layerId, function() {
            map.getCanvas().style.cursor = 'pointer';
          });
          map.on('mouseleave', layerId, function() {
            map.getCanvas().style.cursor = '';
          });
        }
      });
    },
    setTrainMarkers: function(json) {
      onReady(function() {
        var list = JSON.parse(json);
        updateTrainDots(list);

        // 只为少量车次建 DOM 气泡：选中优先，其次等级高的，其余只保留圆点
        // （老机型上 DOM 元素过多会拖慢浏览器主线程）
        var maxLabels = map.getZoom() > 11 ? 40 : 24;
        var labels = list.slice().sort(function(a, b) {
          var ha = a.highlighted ? 0 : 1;
          var hb = b.highlighted ? 0 : 1;
          if (ha !== hb) return ha - hb;
          var la = (a.level === undefined || a.level === null) ? 99 : a.level;
          var lb = (b.level === undefined || b.level === null) ? 99 : b.level;
          if (la !== lb) return la - lb;
          return a.uid < b.uid ? -1 : (a.uid > b.uid ? 1 : 0);
        }).slice(0, maxLabels);

        var seen = {};
        labels.forEach(function(t) {
          if (t) seen[t.uid] = true;
        });
        Object.keys(trainMarkers).forEach(function(uid) {
          if (!seen[uid]) {
            trainMarkers[uid].marker.remove();
            delete trainMarkers[uid];
          }
        });

        // 分帧创建/更新气泡，避免一次性创建几十个 Marker 阻塞 WebView 主线程
        var token = ++trainLabelBuildToken;
        var index = 0;
        function step() {
          if (token !== trainLabelBuildToken) return;
          var end = Math.min(index + 8, labels.length);
          for (; index < end; index++) {
            var t = labels[index];
            if (!t || !t.lines || t.lines.length === 0) continue;
            var key = t.lines.join('\n');
            var item = trainMarkers[t.uid];

            if (!item) {
              var el = document.createElement('div');
              el.style.cssText = 'position:absolute;left:0;top:0;width:9px;height:9px;pointer-events:auto;cursor:pointer;';

              var dot = document.createElement('div');
              dot.style.cssText = 'position:absolute;left:0;top:0;width:9px;height:9px;border-radius:50%;box-sizing:border-box;border:1.5px solid #fff;box-shadow:0 0 3px rgba(0,0,0,0.5);background:' + (t.color || '#8fa3c8') + ';';
              el.appendChild(dot);

              var label = document.createElement('div');
              label.style.cssText = 'position:absolute;left:0;top:0;background:rgba(0,0,0,0.62);color:#fff;padding:2px 5px;border-radius:2px;white-space:nowrap;line-height:1.25;box-shadow:0 1px 3px rgba(0,0,0,0.35);will-change:transform;';
              fillTrainLabel(label, t.lines);
              el.appendChild(label);

              // 注意：不能闭包引用循环变量 t（var 在整个 step 内共享，点击会拿到
              // 本批次最后一趟车），uid 必须写到元素自身再从事件里读回。
              el.dataset.uid = t.uid;
              el.addEventListener('click', function(ev) {
                ev.stopPropagation();
                var self = ev.currentTarget;
                var uid = self && self.dataset ? self.dataset.uid : '';
                if (uid) sendEvent('trainClick', { uid: uid });
              });

              var marker = new maplibregl.Marker({
                element: el, anchor: 'center'
              }).setLngLat([t.lng, t.lat]).addTo(map);

              var created = {
                marker: marker,
                dot: dot,
                label: label,
                key: key,
                level: t.level,
                highlighted: !!t.highlighted,
                labelW: 0,
                labelH: 0,
                needsMeasure: true,
                placement: null
              };
              label.style.transform = 'translate(12px,-8px)';
              trainMarkers[t.uid] = created;
            } else {
              item.marker.setLngLat([t.lng, t.lat]);
              item.level = t.level;
              item.highlighted = !!t.highlighted;
              if (item.key !== key) {
                item.key = key;
                fillTrainLabel(item.label, t.lines);
                item.needsMeasure = true;
              }
              item.dot.style.background = t.color || '#8fa3c8';
            }
          }

          if (index < labels.length) {
            requestAnimationFrame(step);
          } else {
            if (!trainLayoutBound) {
              trainLayoutBound = true;
              map.on('moveend', scheduleTrainLabelLayout);
              map.on('zoomend', scheduleTrainLabelLayout);
              map.on('resize', scheduleTrainLabelLayout);
            }
            scheduleTrainLabelLayout();
          }
        }
        step();
      });
    },
    getBounds: function() {
      var b = map.getBounds();
      return {
        west: b.getWest(), south: b.getSouth(),
        east: b.getEast(), north: b.getNorth()
      };
    },
    setPolylines: function(json) {
      onReady(function() {
        clearPolylines();
        var list = JSON.parse(json);
        polylineCount = list.length;
        list.forEach(function(p, i) {
          var sid = 'poly-' + viewType + '-' + i;
          var lid = 'poly-line-' + viewType + '-' + i;
          var coords = p.points.map(function(pt) { return [pt.lng, pt.lat]; });
          map.addSource(sid, {
            type: 'geojson',
            data: { type: 'Feature', geometry: { type: 'LineString', coordinates: coords }, properties: {} }
          });
          map.addLayer({
            id: lid,
            type: 'line',
            source: sid,
            layout: { 'line-join': 'round', 'line-cap': 'round' },
            paint: { 'line-color': p.color, 'line-width': p.width }
          });
        });
      });
    },
    setCircles: function(json) {
      onReady(function() {
        clearCircles();
        var list = JSON.parse(json);
        if (list.length === 0) return;
        var features = list.map(function(c, i) {
          return {
            type: 'Feature',
            geometry: makeCirclePolygon(c.lat, c.lng, c.radius),
            properties: { color: c.color, fillColor: c.fillColor, index: i }
          };
        });
        var srcId = 'circles-src-' + viewType;
        var fillId = 'circles-fill-' + viewType;
        var strokeId = 'circles-stroke-' + viewType;
        map.addSource(srcId, {
          type: 'geojson',
          data: { type: 'FeatureCollection', features: features }
        });
        map.addLayer({
          id: fillId,
          type: 'fill',
          source: srcId,
          paint: {
            'fill-color': ['get', 'fillColor'],
            'fill-opacity': 0.25
          }
        });
        map.addLayer({
          id: strokeId,
          type: 'line',
          source: srcId,
          paint: {
            'line-color': ['get', 'color'],
            'line-width': 2,
            'line-opacity': 0.8
          }
        });
      });
    },
    setStationLabels: function(json) {
      onReady(function() {
        clearStationLabels();
        var list = JSON.parse(json);
        if (list.length === 0) return;
        var features = list.map(function(s, i) {
          return {
            type: 'Feature',
            geometry: { type: 'Point', coordinates: [s.lng, s.lat] },
            properties: { name: s.name, index: i }
          };
        });
        var srcId = 'station-src-' + viewType;
        var dotId = 'station-dot-' + viewType;
        var labelId = 'station-label-' + viewType;
        map.addSource(srcId, {
          type: 'geojson',
          data: { type: 'FeatureCollection', features: features }
        });
        map.addLayer({
          id: dotId,
          type: 'circle',
          source: srcId,
          paint: {
            'circle-radius': 5,
            'circle-color': '#C62828',
            'circle-stroke-color': '#ffffff',
            'circle-stroke-width': 2
          }
        });
        map.addLayer({
          id: labelId,
          type: 'symbol',
          source: srcId,
          layout: {
            'text-field': ['get', 'name'],
            'text-font': ['Open Sans Regular', 'Arial Unicode MS Regular'],
            'text-size': 14,
            'text-offset': [0, -1.2],
            'text-anchor': 'bottom',
            'text-allow-overlap': true,
            'text-ignore-placement': true,
            'text-keep-upright': true
          },
          paint: {
            'text-color': '#C62828',
            'text-halo-color': 'rgba(255,255,255,0.95)',
            'text-halo-width': 2.5
          }
        });
      });
    },
    setRailwayScheme: function(scheme) {
      onReady(function() {
        railwayScheme = scheme || 'standard';
        applyRailwayScheme(railwayScheme);
      });
    },
    destroy: function() {
      if (touchTapTimer) clearTimeout(touchTapTimer);
      clearMarkers();
      clearTrainMarkers();
      clearPolylines();
      clearCircles();
      clearStationLabels();
      map.remove();
    }
  };
};
''';

class MapMarker {
  final LatLng point;
  final Color color;
  final double size;
  final String? icon;
  final String id;
  final bool hasClick;
  final VoidCallback? onTap;
  final bool isMyLocation;

  MapMarker({
    required this.point,
    this.color = const Color(0xFF9C27B0),
    this.size = 28,
    this.icon,
    this.id = '',
    this.hasClick = false,
    this.onTap,
    this.isMyLocation = false,
  });

  Map<String, dynamic> toJson() => {
    'lat': point.latitude,
    'lng': point.longitude,
    'color': _colorToHex(color),
    'size': size,
    'icon': icon,
    'id': id,
    'hasClick': hasClick,
    'isMyLocation': isMyLocation,
  };
}

class MapPolyline {
  final List<LatLng> points;
  final Color color;
  final double width;

  MapPolyline({required this.points, this.color = Colors.red, this.width = 3});

  Map<String, dynamic> toJson() => {
    'points': points
        .map((p) => {'lat': p.latitude, 'lng': p.longitude})
        .toList(),
    'color': _colorToHex(color),
    'width': width,
  };
}

class MapCircle {
  final LatLng point;
  final double radius;
  final Color color;
  final Color fillColor;

  MapCircle({
    required this.point,
    required this.radius,
    this.color = Colors.red,
    this.fillColor = const Color(0x33FF0000),
  });

  Map<String, dynamic> toJson() => {
    'lat': point.latitude,
    'lng': point.longitude,
    'radius': radius,
    'color': _colorToHex(color),
    'fillColor': _colorToHex(fillColor),
  };
}

class MapStationLabel {
  final String name;
  final LatLng point;

  MapStationLabel({required this.name, required this.point});

  Map<String, dynamic> toJson() => {
    'name': name,
    'lat': point.latitude,
    'lng': point.longitude,
  };
}

/// 列车位置气泡：圆点 + 黑色背景多行标注
///
/// [lines] 第一行为车次，其余行为附加信息（下一站 / 正晚点 / 参考速度）。
class MapTrainMarker {
  final String uid;
  final LatLng point;
  final Color color;
  final List<String> lines;
  final int level;
  final bool highlighted;

  MapTrainMarker({
    required this.uid,
    required this.point,
    required this.lines,
    this.color = const Color(0xFF8FA3C8),
    this.level = 99,
    this.highlighted = false,
  });

  Map<String, dynamic> toJson() => {
    'uid': uid,
    'lat': point.latitude,
    'lng': point.longitude,
    'color': _colorToHex(color),
    'lines': lines,
    'level': level,
    'highlighted': highlighted,
  };
}

String _colorToHex(Color c) {
  final red = (c.r * 255)
      .round()
      .clamp(0, 255)
      .toRadixString(16)
      .padLeft(2, '0');
  final green = (c.g * 255)
      .round()
      .clamp(0, 255)
      .toRadixString(16)
      .padLeft(2, '0');
  final blue = (c.b * 255)
      .round()
      .clamp(0, 255)
      .toRadixString(16)
      .padLeft(2, '0');
  return '#$red$green$blue';
}

class _QueuedMapMove {
  final LatLng center;
  final double zoom;

  const _QueuedMapMove(this.center, this.zoom);
}

/// 地图可视范围（经纬度，与地图坐标系一致）
class MapBounds {
  final double west;
  final double south;
  final double east;
  final double north;

  const MapBounds({
    required this.west,
    required this.south,
    required this.east,
    required this.north,
  });
}

class MapLibreController {
  dynamic _impl;
  bool _isReady = false;
  final List<_QueuedMapMove> _pendingMoves = [];

  void attach(dynamic impl) {
    _impl = impl;
    _isReady = true;
    _flushPendingMoves();
  }

  void detach() {
    _impl = null;
    _isReady = false;
  }

  bool get isReady => _isReady;

  void move(LatLng center, double zoom) {
    final move = _QueuedMapMove(center, zoom);
    if (!_isReady || _impl == null) {
      _pendingMoves.add(move);
      return;
    }
    _impl.move(center.latitude, center.longitude, zoom);
  }

  /// 切换铁路线网配色：standard / speed / electrified
  void setRailwayScheme(String scheme) {
    _impl?.setRailwayScheme(scheme);
  }

  void _flushPendingMoves() {
    if (!_isReady || _impl == null || _pendingMoves.isEmpty) return;
    final pending = List<_QueuedMapMove>.from(_pendingMoves);
    _pendingMoves.clear();
    for (final move in pending) {
      _impl.move(move.center.latitude, move.center.longitude, move.zoom);
    }
  }

  double get zoom {
    final z = _impl?.zoom;
    return z is double ? z : (z is int ? z.toDouble() : 0.0);
  }

  LatLng get center {
    final c = _impl?.center;
    if (c == null) return LatLng(0, 0);
    return LatLng(c['lat'] as double, c['lng'] as double);
  }

  /// 当前可视范围；地图尚未就绪时返回 null
  MapBounds? get bounds {
    final b = _impl?.bounds;
    if (b is! Map) return null;
    final west = b['west'];
    final south = b['south'];
    final east = b['east'];
    final north = b['north'];
    if (west is! num || south is! num || east is! num || north is! num) {
      return null;
    }
    return MapBounds(
      west: west.toDouble(),
      south: south.toDouble(),
      east: east.toDouble(),
      north: north.toDouble(),
    );
  }
}

typedef MapTapCallback = void Function(LatLng point);
typedef MapMoveCallback = void Function(bool hasGesture);

class MapLibreMapWidget extends StatefulWidget {
  final LatLng initialCenter;
  final double initialZoom;
  final List<MapMarker> markers;
  final List<MapPolyline> polylines;
  final List<MapCircle> circles;
  final List<MapStationLabel> stationLabels;
  final List<MapTrainMarker> trainMarkers;
  final MapTapCallback? onMapTap;
  final MapMoveCallback? onPositionChanged;
  final ValueChanged<String>? onTrainTap;
  final VoidCallback? onMapReady;
  final MapLibreController? controller;

  const MapLibreMapWidget({
    super.key,
    required this.initialCenter,
    required this.initialZoom,
    this.markers = const [],
    this.polylines = const [],
    this.circles = const [],
    this.stationLabels = const [],
    this.trainMarkers = const [],
    this.onMapTap,
    this.onPositionChanged,
    this.onTrainTap,
    this.onMapReady,
    this.controller,
  });

  @override
  State<MapLibreMapWidget> createState() => platform.createMapLibreState();
}
