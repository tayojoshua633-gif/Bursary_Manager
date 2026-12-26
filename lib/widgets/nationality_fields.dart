// lib/widgets/nationality_fields.dart
//
// Nationality, State of Origin and LGA fields shared by Add Student and
// Edit Student. Nationality is a country dropdown (Nigeria by default).
// For Nigeria, State and LGA are dropdowns; for any other country they are
// typed in. The values live in the three controllers the screen saves from.

import 'package:flutter/material.dart';

import '../utils/countries.dart';
import '../utils/nigeria_states_lgas.dart';

class NationalityFields extends StatefulWidget {
  final TextEditingController nationality;
  final TextEditingController stateOfOrigin;
  final TextEditingController lga;

  /// Space between the fields.
  final double spacing;

  /// Gives the fields a white fill (for use on a tinted card).
  final bool filled;

  /// Adds "(Optional)" to the labels.
  final bool markOptional;

  /// Optional focus nodes for keyboard (Tab / Enter) navigation: one per
  /// field, and [nextFocus] for the field after LGA.
  final FocusNode? nationalityFocus;
  final FocusNode? stateFocus;
  final FocusNode? lgaFocus;
  final FocusNode? nextFocus;

  const NationalityFields({
    super.key,
    required this.nationality,
    required this.stateOfOrigin,
    required this.lga,
    this.spacing = 12,
    this.filled = false,
    this.markOptional = false,
    this.nationalityFocus,
    this.stateFocus,
    this.lgaFocus,
    this.nextFocus,
  });

  @override
  State<NationalityFields> createState() => _NationalityFieldsState();
}

class _NationalityFieldsState extends State<NationalityFields> {
  @override
  void initState() {
    super.initState();
    // Put saved values into the lists' spelling ("NIGERIA" => "Nigeria",
    // "LAGOS" => "Lagos"), defaulting an empty nationality to Nigeria.
    // A value the lists don't know is kept as it is.
    final rawCountry = widget.nationality.text.trim();
    widget.nationality.text = Countries.match(rawCountry) ??
        (rawCountry.isEmpty ? Countries.nigeria : rawCountry);

    if (_isNigeria) {
      final state = NigeriaStatesLgas.matchState(widget.stateOfOrigin.text);
      widget.stateOfOrigin.text = state ?? widget.stateOfOrigin.text.trim();
      final lga = NigeriaStatesLgas.matchLga(state, widget.lga.text);
      widget.lga.text = lga ?? widget.lga.text.trim();
    }
  }

  bool get _isNigeria => widget.nationality.text == Countries.nigeria;

  String? _valueOf(TextEditingController c) =>
      c.text.isEmpty ? null : c.text;

  void _onCountrySelected(String? country) {
    if (country == null || country == widget.nationality.text) return;
    setState(() {
      widget.nationality.text = country;
      widget.stateOfOrigin.clear();
      widget.lga.clear();
    });
  }

  void _onStateSelected(String? state) {
    if (state == widget.stateOfOrigin.text) return;
    setState(() {
      widget.stateOfOrigin.text = state ?? '';
      widget.lga.clear();
    });
  }

  void _onLgaSelected(String? lga) {
    setState(() => widget.lga.text = lga ?? '');
  }

  String _label(String text) => widget.markOptional ? '$text (Optional)' : text;

  InputDecoration _decoration(String label) => InputDecoration(
        labelText: _label(label),
        border: const OutlineInputBorder(),
        filled: widget.filled ? true : null,
        fillColor: widget.filled ? Colors.white : null,
      );

  /// [options] plus [current] when it is a saved value not in the list, so
  /// it still shows (and is kept on save) instead of a blank dropdown.
  List<DropdownMenuItem<String>> _items(List<String> options, String? current) {
    final values = [
      if (current != null && !options.contains(current)) current,
      ...options,
    ];
    return values
        .map((v) => DropdownMenuItem(
              value: v,
              child: Text(v, overflow: TextOverflow.ellipsis),
            ))
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final country = _valueOf(widget.nationality);
    final state = _valueOf(widget.stateOfOrigin);
    final lga = _valueOf(widget.lga);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DropdownButtonFormField<String>(
          focusNode: widget.nationalityFocus,
          initialValue: country,
          isExpanded: true,
          menuMaxHeight: 400,
          decoration: _decoration('Nationality'),
          items: _items(Countries.all, country),
          onChanged: _onCountrySelected,
        ),
        SizedBox(height: widget.spacing),
        if (_isNigeria) ...[
          DropdownButtonFormField<String>(
            key: const ValueKey('state-dropdown'),
            focusNode: widget.stateFocus,
            initialValue: state,
            isExpanded: true,
            menuMaxHeight: 400,
            decoration: _decoration('State of Origin'),
            items: _items(NigeriaStatesLgas.states, state),
            onChanged: _onStateSelected,
          ),
          SizedBox(height: widget.spacing),
          DropdownButtonFormField<String>(
            // A new key per state rebuilds the LGA dropdown when the state
            // changes, so an LGA from the old state never stays selected.
            key: ValueKey('lga-dropdown-$state'),
            focusNode: widget.lgaFocus,
            initialValue: lga,
            isExpanded: true,
            menuMaxHeight: 400,
            decoration: _decoration('Local Government Area (LGA)'),
            items: _items(NigeriaStatesLgas.lgasForState(state), lga),
            onChanged: state == null ? null : _onLgaSelected,
          ),
        ] else ...[
          TextFormField(
            key: ValueKey('state-text-$country'),
            controller: widget.stateOfOrigin,
            focusNode: widget.stateFocus,
            textInputAction: TextInputAction.next,
            onFieldSubmitted: (_) => widget.lgaFocus?.requestFocus(),
            decoration: _decoration('State of Origin'),
          ),
          SizedBox(height: widget.spacing),
          TextFormField(
            key: ValueKey('lga-text-$country'),
            controller: widget.lga,
            focusNode: widget.lgaFocus,
            textInputAction: TextInputAction.next,
            onFieldSubmitted: (_) => widget.nextFocus?.requestFocus(),
            decoration: _decoration('Local Government Area (LGA)'),
          ),
        ],
      ],
    );
  }
}
