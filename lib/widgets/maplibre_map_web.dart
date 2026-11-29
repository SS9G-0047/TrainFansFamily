import 'dart:convert';
import 'dart:js' as js;
import 'dart:js_interop';
import 'dart:html' as html;
import 'dart:async';
import 'dart:ui_web' as ui_web;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:latlong2/latlong.dart';

import 'maplibre_map.dart';

State<MapLibreMapWidget> createMapLibreState() => _MapLibreMapWebState();

class _MapLibreMapWebState extends State<MapLibreMapWidget> {
  String? _viewType;
  bool _ready = false;
  String? _styleJson;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    _styleJson = resolveMapStyle(
      await rootBundle.loadString(maplibreStyleAssetPath),
    );
    _viewType = 'maplibre-${identityHashCode(this)}';

    _ensureControllerScript();

    if (js.context['__mapEventCallbacks'] == null) {
      js.context['__mapEventCallbacks'] = js.JsObject(js.context['Object']);
    }
    js.context['__retryInitMap'] = ((String divId, String viewType) {
      if (viewType == _viewType) _initMap(divId);
    }).toJS;
    (js.context['__mapEventCallbacks'] as js.JsObject)[_viewType!] =
      _handleJsEvent.toJS;

    ui_web.platformViewRegistry.registerViewFactory(_viewType!, (int viewId) {
      final div = html.DivElement()
        ..id = 'maplibre-div-$_viewType'
        ..style.width = '100%'
        ..style.height = '100%';
      Timer(const Duration(milliseconds: 50), () => _initMap(div.id));
      return div;
    });

    if (mounted) setState(() => _ready = true);
  }

  void _ensureControllerScript() {
    if (js.context['__mapControllerInjected'] == true) return;
    final script = html.ScriptElement()..text = kMapControllerJs;
    html.document.head!.append(script);
    js.context['__mapControllerInjected'] = true;
  }

  void _initMap(String divId) {
    js.context['__mapStyle_$_viewType'] = _styleJson;

    final code = """
      (function() {
        var container = document.getElementById('$divId');
        if (!container || typeof maplibregl === 'undefined') {
          setTimeout(function() { window.__retryInitMap && window.__retryInitMap('$divId', '$_viewType'); }, 50);
          return;
        }
        try {
          var style = JSON.parse(window['__mapStyle_$_viewType']);
          var map = new maplibregl.Map({
            container: container,
            style: style,
            center: [${widget.initialCenter.longitude}, ${widget.initialCenter.latitude}],
            zoom: ${widget.initialZoom},
            minZoom: $maplibreMinZoom,
            maxZoom: $maplibreMaxZoom,
            dragRotate: false,
            touchPitch: false,
            attributionControl: false
          });
          map.on('load', function() {
            setTimeout(function() { map.resize(); }, 50);
            setTimeout(function() { map.resize(); }, 200);
          });
          map.on('error', function(e) {
            console.error('MapLibre Web error: ' + (e && e.error ? e.error.message : 'unknown'));
          });
          window.__mapControllers = window.__mapControllers || {};
          window.__mapControllers['$_viewType'] = window.createMapController(map, '$_viewType');
        } catch (e) {
          console.error('MapLibre Web init error: ' + e.message);
        }
      })();
    """;
    js.context.callMethod('eval', [code]);

    // Don't attach controller yet — wait for JS 'ready' event
    // so that move() calls work when the map is actually loaded.
  }

  js.JsObject? _getController() {
    final controllers = js.context['__mapControllers'];
    if (controllers == null) return null;
    final ctrl = (controllers as js.JsObject)[_viewType!];
    return ctrl as js.JsObject?;
  }

  void _handleJsEvent(String jsonStr) {
    if (!mounted) return;
    final event = jsonDecode(jsonStr) as Map<String, dynamic>;
    final type = event['type'] as String;
    final data = event['data'] as Map<String, dynamic>? ?? {};

    switch (type) {
      case 'ready':
        if (mounted) {
          setState(() => _ready = true);
          widget.controller?.attach(_WebControllerImpl(_viewType!));
        }
        _updateAll();
        widget.onMapReady?.call();
        break;
      case 'tap':
        if (widget.onMapTap != null) {
          widget.onMapTap!(LatLng(
            (data['lat'] as num).toDouble(),
            (data['lng'] as num).toDouble(),
          ));
        }
        break;
      case 'move':
        if (widget.onPositionChanged != null) {
          widget.onPositionChanged!(data['hasGesture'] == true);
        }
        break;
      case 'markerClick':
        final id = data['id'] as String;
        for (final m in widget.markers) {
          if (m.id == id) {
            m.onTap?.call();
            break;
          }
        }
        break;
      case 'trainClick':
        final uid = data['uid'] as String?;
        if (uid != null && uid.isNotEmpty) {
          widget.onTrainTap?.call(uid);
        }
        break;
    }
  }

  void _updateAll() {
    _updateMarkers();
    _updatePolylines();
    _updateCircles();
    _updateStationLabels();
    _updateTrainMarkers();
  }

  void _updateMarkers() {
    final ctrl = _getController();
    if (ctrl == null) return;
    final json = jsonEncode(widget.markers.map((m) => m.toJson()).toList());
    ctrl.callMethod('setMarkers', [json]);
  }

  void _updatePolylines() {
    final ctrl = _getController();
    if (ctrl == null) return;
    final json = jsonEncode(widget.polylines.map((p) => p.toJson()).toList());
    ctrl.callMethod('setPolylines', [json]);
  }

  void _updateCircles() {
    final ctrl = _getController();
    if (ctrl == null) return;
    final json = jsonEncode(widget.circles.map((c) => c.toJson()).toList());
    ctrl.callMethod('setCircles', [json]);
  }

  void _updateStationLabels() {
    final ctrl = _getController();
    if (ctrl == null) return;
    final json =
        jsonEncode(widget.stationLabels.map((s) => s.toJson()).toList());
    ctrl.callMethod('setStationLabels', [json]);
  }

  void _updateTrainMarkers() {
    final ctrl = _getController();
    if (ctrl == null) return;
    final json =
        jsonEncode(widget.trainMarkers.map((t) => t.toJson()).toList());
    ctrl.callMethod('setTrainMarkers', [json]);
  }

  @override
  void didUpdateWidget(MapLibreMapWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.markers, widget.markers)) _updateMarkers();
    if (!identical(oldWidget.polylines, widget.polylines)) _updatePolylines();
    if (!identical(oldWidget.circles, widget.circles)) _updateCircles();
    if (!identical(oldWidget.stationLabels, widget.stationLabels)) {
      _updateStationLabels();
    }
    if (!identical(oldWidget.trainMarkers, widget.trainMarkers)) {
      _updateTrainMarkers();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready) return const ColoredBox(color: Color(0xFFe5e5e5));
    return HtmlElementView(viewType: _viewType!);
  }

  @override
  void dispose() {
    final ctrl = _getController();
    ctrl?.callMethod('destroy', []);
    widget.controller?.detach();
    final callbacks = js.context['__mapEventCallbacks'] as js.JsObject?;
    callbacks?.deleteProperty(_viewType!);
    super.dispose();
  }
}

class _WebControllerImpl {
  final String _viewType;
  _WebControllerImpl(this._viewType);

  js.JsObject? _get() {
    final controllers = js.context['__mapControllers'];
    if (controllers == null) return null;
    return (controllers as js.JsObject)[_viewType] as js.JsObject?;
  }

  void move(double lat, double lng, double zoom) {
    _get()?.callMethod('moveTo', [lat, lng, zoom]);
  }

  void setRailwayScheme(String scheme) {
    _get()?.callMethod('setRailwayScheme', [scheme]);
  }

  double get zoom {
    final result = _get()?.callMethod('getZoom');
    if (result is num) return result.toDouble();
    return 0.0;
  }

  Map<String, double> get center {
    final result = _get()?.callMethod('getCenter');
    if (result is js.JsObject) {
      return {
        'lat': (result['lat'] as num).toDouble(),
        'lng': (result['lng'] as num).toDouble(),
      };
    }
    return {'lat': 0.0, 'lng': 0.0};
  }

  Map<String, double>? get bounds {
    final result = _get()?.callMethod('getBounds');
    if (result is js.JsObject) {
      final west = result['west'];
      final south = result['south'];
      final east = result['east'];
      final north = result['north'];
      if (west is num && south is num && east is num && north is num) {
        return {
          'west': west.toDouble(),
          'south': south.toDouble(),
          'east': east.toDouble(),
          'north': north.toDouble(),
        };
      }
    }
    return null;
  }
}
