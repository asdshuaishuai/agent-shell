import 'package:agent_shell_mvp/models/mini_app.dart';
import 'package:agent_shell_mvp/services/acp_session.dart';

Future<void> main() async {
  const app = MiniApp(
    id: 'probe-dsh',
    name: 'dsh ACP probe',
    kind: MiniAppKind.acp,
    accentHex: '#0F766E',
    acp: AcpSpec(transport: AcpTransportKind.local, target: 'dsh'),
  );
  final session = await AcpSession.connect(app);
  print('ACP_SESSION=${session.sessionId}');
  await session.dispose();
}
