import 'package:a2ui_core/a2ui_core.dart';
import 'package:a2ui_flutter/a2ui_flutter.dart';
import 'package:a2ui_flutter/basic_catalog.dart';
import 'package:json_schema_builder/json_schema_builder.dart';

import '../widgets/diff_view.dart';
import '../widgets/file_tree_view.dart';
import '../widgets/terminal_view.dart';

/// A2UI catalog that extends the basic catalog with agent-specific components.
///
/// Agents that know this catalog can emit `Diff` and `Terminal` as first-class
/// components instead of stuffing text into `Text`.
const agentCatalogId = 'https://agent-shell.local/a2ui/agent.json';

CatalogImplementation agentCatalog() {
  final base = basicCatalog();

  final diff = ComponentImplementation(
    name: 'Diff',
    schema: Schema.object(
      properties: {
        'path': CommonSchemasV1.dynamicString,
        'oldText': CommonSchemasV1.dynamicString,
        'newText': CommonSchemasV1.dynamicString,
      },
      required: ['path', 'newText'],
    ),
    builder: (context, node, props, buildChild) => DiffView(
      path: props.string('path') ?? '',
      oldText: props.string('oldText'),
      newText: props.string('newText') ?? '',
    ),
  );

  final fileTree = ComponentImplementation(
    name: 'FileTree',
    schema: Schema.object(
      properties: {
        'root': CommonSchemasV1.dynamicString,
        'paths': CommonSchemasV1.dynamicStringList,
      },
      required: ['paths'],
    ),
    builder: (context, node, props, buildChild) {
      final raw = props.value('paths');
      final paths = raw is List
          ? raw.whereType<String>().toList()
          : const <String>[];
      return FileTreeView(root: props.string('root'), paths: paths);
    },
  );

  final terminal = ComponentImplementation(
    name: 'Terminal',
    schema: Schema.object(
      properties: {
        'command': CommonSchemasV1.dynamicString,
        'output': CommonSchemasV1.dynamicString,
      },
      required: ['output'],
    ),
    builder: (context, node, props, buildChild) => TerminalView(
      command: props.string('command'),
      output: props.string('output') ?? '',
    ),
  );

  return CatalogImplementation(
    id: agentCatalogId,
    components: [...base.components.values, diff, terminal, fileTree],
    functions: base.functions.values.toList(),
    schemaId: base.schemaId,
    title: 'Agent Shell catalog',
    description: 'The basic catalog plus Diff and Terminal components.',
    protocolVersion: base.protocolVersion,
    instructions: base.instructions,
    definitions: base.definitions,
  );
}
