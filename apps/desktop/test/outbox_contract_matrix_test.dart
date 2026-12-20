import 'package:amalfi_pos_desktop/services/rpc_invoker.dart';
import 'package:amalfi_pos_desktop/services/supabase_sync_transport.dart';
import 'package:core_sync/core_sync.dart';
import 'package:flutter_test/flutter_test.dart';

class _UnusedInvoker implements RpcInvoker {
  int calls = 0;

  @override
  Future<Map<String, dynamic>> invoke(
    String function,
    Map<String, dynamic> payload,
  ) async {
    calls++;
    throw StateError('An unsupported operation must not invoke an RPC');
  }
}

void main() {
  const unsupported = [
    'configure_local_workspace',
    'create_local_product',
    'record_cash_movement',
    'open_cash_session',
    'adjust_inventory',
    'upsert_dining_table',
    'open_dining_session',
    'add_dining_session_item',
    'remove_dining_session_item',
    'generate_local_precuenta',
    'close_empty_dining_session',
    'send_production_order',
    'update_production_order',
  ];
  for (final operation in unsupported) {
    test('$operation never becomes a fabricated remote success', () async {
      final invoker = _UnusedInvoker();
      final transport = SupabaseSyncTransport(invoker: invoker);
      final result = await transport.send(
        SyncEnvelope(
          operationId: 'outbox-$operation',
          idempotencyKey: 'synthetic-$operation',
          operationType: operation,
          entityId: 'entity-$operation',
          organizationId: 'organization-test',
          terminalId: 'terminal-test',
          baseVersion: 1,
          payloadJson: '{}',
        ),
      );
      expect(invoker.calls, 0);
      expect(result.receipt, isNull);
      expect(result.conflict, isNull);
      expect(result.error?.code, 'OPERATION_UNSUPPORTED');
      expect(result.error?.retryable, isFalse);
    });
  }
}
