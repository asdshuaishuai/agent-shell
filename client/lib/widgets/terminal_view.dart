import 'package:flutter/material.dart';

class TerminalView extends StatelessWidget {
  const TerminalView({super.key, this.command, required this.output});

  final String? command;
  final String output;

  @override
  Widget build(BuildContext context) {
    const terminalBackground = Color(0xFF111827);
    const terminalText = Color(0xFFE5E7EB);
    const promptColor = Color(0xFF34D399);
    const mono = TextStyle(fontFamily: 'monospace', fontSize: 12, height: 1.4);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: terminalBackground,
        borderRadius: BorderRadius.circular(8),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (command != null && command!.isNotEmpty)
              SelectableText(
                '\$ $command',
                style: mono.copyWith(color: promptColor),
              ),
            SelectableText(output, style: mono.copyWith(color: terminalText)),
          ],
        ),
      ),
    );
  }
}
