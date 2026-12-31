import 'package:flutter/material.dart';

class LibraryNameField extends StatefulWidget {
  const LibraryNameField({
    super.key,
    required this.initialValue,
    required this.onChanged,
    required this.suggestion,
    this.label,
    this.hint,
    this.autofocus = true,
    this.next = false,
  });

  final String initialValue;
  final ValueChanged<String> onChanged;
  final String? suggestion;
  final String? label;
  final String? hint;
  final bool autofocus;
  final bool next;

  @override
  State<LibraryNameField> createState() => _LibraryNameFieldState();
}

class _LibraryNameFieldState extends State<LibraryNameField> {
  late final _controller = TextEditingController(text: widget.initialValue);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final suggestion = widget.suggestion;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextFormField(
          controller: _controller,
          autofocus: widget.autofocus,
          textInputAction: widget.next ? TextInputAction.next : null,
          onChanged: widget.onChanged,
          decoration: InputDecoration(
            labelText: widget.label,
            hintText: widget.hint,
            border: const OutlineInputBorder(),
            errorMaxLines: 3,
            errorText: suggestion == null
                ? null
                : 'Name already in use here. Edit it or use the suggestion.',
          ),
        ),
        if (suggestion != null)
          TextButton(
            onPressed: () {
              _controller.value = TextEditingValue(
                text: suggestion,
                selection: TextSelection.collapsed(offset: suggestion.length),
              );
              widget.onChanged(suggestion);
            },
            child: Text('Use “$suggestion”'),
          ),
      ],
    );
  }
}
