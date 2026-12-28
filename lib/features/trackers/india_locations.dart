import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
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

class IndiaLocationFields extends StatefulWidget {
  const IndiaLocationFields({
    super.key,
    required this.value,
    required this.existing,
    required this.onChanged,
    required this.zone,
    required this.onZoneChanged,
    required this.zoneStates,
    this.compact = false,
    this.allowUnchangedLocation = false,
  });

  final String value;
  final Map<String, List<String>> existing;
  final ValueChanged<String> onChanged;
  final String zone;
  final ValueChanged<String> onZoneChanged;
  final Map<String, List<String>> zoneStates;
  final bool compact;
  final bool allowUnchangedLocation;

  @override
  State<IndiaLocationFields> createState() => _IndiaLocationFieldsState();
}

class _IndiaLocationFieldsState extends State<IndiaLocationFields> {
  late String selectedZone = widget.zone;
  late String selectedCity = widget.value;
  String cityName(String stored) => stored.split(',').first.trim();

  Iterable<String> matches(Iterable<String> options, String query) {
    final text = query.trim().toLowerCase();
    final names = options.toSet().toList()..sort();
    return [
      ...names.where((name) => name.toLowerCase().startsWith(text)),
      ...names.where(
        (name) =>
            name.toLowerCase().contains(text) &&
            !name.toLowerCase().startsWith(text),
      ),
    ].take(12);
  }

  Iterable<String> zoneCities(Map<String, List<String>> catalog) {
    final states = widget.zoneStates[selectedZone] ?? const [];
    return states.expand((state) => catalog[state] ?? const <String>[]);
  }

  Iterable<String> suggestions(
    Map<String, List<String>> catalog,
    String query,
  ) {
    final known =
        matches({
          ...zoneCities(catalog),
          ...(widget.existing[selectedZone] ?? const <String>[]).where(
            (city) => city.contains(','),
          ),
        }, query).toList();
    final text = query.trim();
    if (text.isEmpty || known.isNotEmpty) return known;
    if (catalog.values
        .expand((cities) => cities)
        .any((city) => cityName(city).toLowerCase() == text.toLowerCase()))
      return known;
    final states = widget.zoneStates[selectedZone] ?? const [];
    return states.map((state) => '$text, ${IndiaLocations._stateNames[state]}');
  }

  void changeZone(String input) {
    final zone = input.trim().toUpperCase();
    widget.onZoneChanged(zone);
    if (!widget.zoneStates.containsKey(zone) || zone == selectedZone) return;
    setState(() {
      selectedZone = zone;
      selectedCity = '';
    });
    widget.onChanged('');
  }

  void changeCity(String input) {
    final text = input.trim();
    if (cityName(selectedCity).toLowerCase() == text.toLowerCase()) return;
    final catalog = IndiaLocations._cityValuesByState;
    final saved =
        catalog == null
            ? <String>{}
            : zoneCities(catalog)
                .where(
                  (city) => cityName(city).toLowerCase() == text.toLowerCase(),
                )
                .toSet();
    selectedCity = saved.length == 1 ? saved.first : text;
    widget.onChanged(selectedCity);
  }

  void selectCity(String city) {
    selectedCity = city;
    widget.onChanged(city);
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Autocomplete<String>(
        initialValue: TextEditingValue(text: selectedZone),
        optionsBuilder: (input) => matches(widget.zoneStates.keys, input.text),
        onSelected: changeZone,
        fieldViewBuilder:
            (context, controller, focusNode, submit) => TextFormField(
              controller: controller,
              focusNode: focusNode,
              decoration: InputDecoration(
                labelText: 'Zone',
                hintText: 'Search zone',
                prefixIcon: const Icon(Icons.search),
                counterText: '',
                isDense: widget.compact,
                contentPadding:
                    widget.compact
                        ? const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        )
                        : null,
              ),
              onChanged: changeZone,
              validator: (input) {
                final text = input?.trim().toUpperCase() ?? '';
                if (widget.allowUnchangedLocation &&
                    text == widget.zone.trim().toUpperCase() &&
                    selectedCity == widget.value)
                  return null;
                return widget.zoneStates.containsKey(text)
                    ? null
                    : 'Choose a valid zone';
              },
              onFieldSubmitted: (_) => submit(),
            ),
      ),
      SizedBox(height: widget.compact ? 0 : 10),
      LayoutBuilder(
        builder:
            (context, bounds) => Autocomplete<String>(
              key: ValueKey(selectedZone),
              initialValue: TextEditingValue(text: cityName(selectedCity)),
              displayStringForOption: cityName,
              optionsBuilder: (input) {
                final catalog = IndiaLocations._cityValuesByState;
                if (catalog != null) return suggestions(catalog, input.text);
                return IndiaLocations._cityCatalog.then(
                  (catalog) => suggestions(catalog, input.text),
                );
              },
              onSelected: selectCity,
              optionsViewBuilder:
                  (context, select, options) => Align(
                    alignment: Alignment.topLeft,
                    child: Material(
                      elevation: 5,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: bounds.maxWidth,
                          maxHeight: 240,
                        ),
                        child: ListView.builder(
                          padding: EdgeInsets.zero,
                          shrinkWrap: true,
                          itemCount: options.length,
                          itemBuilder: (context, index) {
                            final city = options.elementAt(index);
                            return ListTile(
                              title: Text(cityName(city)),
                              subtitle:
                                  city.contains(',')
                                      ? Text(
                                        city
                                            .substring(city.indexOf(',') + 1)
                                            .trim(),
                                      )
                                      : null,
                              onTap: () => select(city),
                            );
                          },
                        ),
                      ),
                    ),
                  ),
              fieldViewBuilder:
                  (context, controller, focusNode, submit) => TextFormField(
                    controller: controller,
                    focusNode: focusNode,
                    enabled: widget.zoneStates.containsKey(selectedZone),
                    maxLength: 120,
                    decoration: InputDecoration(
                      labelText: 'City',
                      hintText: 'Search or enter city',
                      prefixIcon: const Icon(Icons.search),
                      counterText: '',
                      isDense: widget.compact,
                      contentPadding:
                          widget.compact
                              ? const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 10,
                              )
                              : null,
                    ),
                    onChanged: changeCity,
                    validator: (input) {
                      if (input == null || input.trim().isEmpty)
                        return 'Required';
                      if (widget.allowUnchangedLocation &&
                          selectedZone == widget.zone &&
                          selectedCity == widget.value)
                        return null;
                      return selectedCity.contains(',')
                          ? null
                          : 'Choose a city suggestion to link its state';
                    },
                    onFieldSubmitted: (_) => submit(),
                  ),
            ),
      ),
    ],
  );
}
