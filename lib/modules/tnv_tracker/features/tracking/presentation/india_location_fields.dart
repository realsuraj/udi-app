import 'package:flutter/material.dart';
import '../data/india_locations.dart';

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
    return states.map((state) => '$text, ${IndiaLocations.stateName(state)}');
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
    final catalog = IndiaLocations.cachedCatalog;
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
        onSelected: (zone) {
          changeZone(zone);
          FocusManager.instance.primaryFocus?.unfocus();
        },
        fieldViewBuilder:
            (context, controller, focusNode, submit) => TextFormField(
              controller: controller,
              focusNode: focusNode,
              onTapOutside: (_) => focusNode.unfocus(),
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
                final catalog = IndiaLocations.cachedCatalog;
                if (catalog != null) return suggestions(catalog, input.text);
                return IndiaLocations.cityCatalog.then(
                  (catalog) => suggestions(catalog, input.text),
                );
              },
              onSelected: (city) {
                selectCity(city);
                FocusManager.instance.primaryFocus?.unfocus();
              },
              optionsViewBuilder:
                  (context, select, options) => Align(
                    alignment: Alignment.topLeft,
                    child: TextFieldTapRegion(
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
                  ),
              fieldViewBuilder:
                  (context, controller, focusNode, submit) => TextFormField(
                    controller: controller,
                    focusNode: focusNode,
                    onTapOutside: (_) => focusNode.unfocus(),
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
