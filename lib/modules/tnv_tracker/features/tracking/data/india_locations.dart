import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';

// Same data version and CDN paths as the Super Admin location selector.
class IndiaLocations {
  static final _client = Dio(
    BaseOptions(
      baseUrl:
          'https://cdn.jsdelivr.net/npm/@countrystatecity/countries-browser@3.0.2/dist/data/',
      connectTimeout: const Duration(seconds: 5),
      receiveTimeout: const Duration(seconds: 5),
    ),
  );
  static final _fallback = rootBundle
      .loadString('assets/india_locations/india.json')
      .then((value) => jsonDecode(value) as Map<String, dynamic>);
  static Map<String, List<String>>? _cityValuesByState;
  static final _stateNames = <String, String>{};
  static final Future<Map<String, List<String>>> _cityCatalog = _fallback.then((
    data,
  ) {
    final cities = data['cities'] as Map<String, dynamic>;
    for (final state in data['states'] as List) {
      _stateNames[state['iso2'] as String] = state['name'] as String;
    }
    return _cityValuesByState = {
      for (final state in data['states'] as List)
        state['iso2'] as String: [
          for (final city in (cities[state['iso2']] as List? ?? []))
            '$city, ${state['name']}',
        ],
    };
  });

  static String? stateName(String code) => _stateNames[code];
  static Map<String, List<String>>? get cachedCatalog => _cityValuesByState;
  static Future<Map<String, List<String>>> get cityCatalog => _cityCatalog;

  static Future<List<String>> allCities() async =>
      (await _cityCatalog).values.expand((cities) => cities).toList();
  static Future<List<Map<String, dynamic>>>? _states;
  static List<Map<String, dynamic>>? _stateValues;
  static final _cities = <String, Future<List<String>>>{};

  static Future<List<Map<String, dynamic>>> states() =>
      _stateValues != null
          ? Future.value(_stateValues!)
          : (_states ??= _loadStates());

  static Future<List<Map<String, dynamic>>> _loadStates() async {
    List<dynamic> values;
    try {
      values = (await _client.get<List<dynamic>>('states/IN.json')).data ?? [];
    } catch (_) {
      values = [];
    }
    if (values.isEmpty) values = (await _fallback)['states'] as List;
    _stateValues =
        values.cast<Map<String, dynamic>>()..sort(
          (a, b) => (a['name'] as String).compareTo(b['name'] as String),
        );
    return _stateValues!;
  }

  static Future<List<String>> cities(
    String code,
  ) => _cities.putIfAbsent(code, () async {
    List<String> names;
    try {
      final values =
          (await _client.get<List<dynamic>>('cities/IN-$code.json')).data ?? [];
      names = values.map((value) => value['name'] as String).toList();
    } catch (_) {
      names = [];
    }
    if (names.isEmpty)
      names = ((await _fallback)['cities'][code] as List? ?? []).cast<String>();
    return names.toSet().toList()..sort();
  });
}
