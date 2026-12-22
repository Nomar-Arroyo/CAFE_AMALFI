import 'dart:convert';
import 'dart:io';

import 'package:amalfi_pos_desktop/services/rpc_invoker.dart';
import 'package:amalfi_pos_desktop/services/supabase_config.dart';
import 'package:amalfi_pos_desktop/services/supabase_sync_transport.dart';
import 'package:core_sync/core_sync.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeInvoker implements RpcInvoker {
  _FakeInvoker(this._handler);

  final Future<Map<String, dynamic>> Function(
    String function,
    Map<String, dynamic> payload,
  )
  _handler;
  final List<({String function, Map<String, dynamic> payload})> calls = [];

  @override
  Future<Map<String, dynamic>> invoke(
    String function,
    Map<String, dynamic> payload,
  ) {
    calls.add((function: function, payload: payload));
    return _handler(function, payload);
  }
}

SyncEnvelope _saleEnvelope({
  String operationType = 'confirm_sale',
  String idempotencyKey = 'sale-key',
  String entityId = 'sale-1',
  Map<String, dynamic>? payload,
}) {
  final body =
      payload ??
      {
        'schema_version': 'sale.v1',
        'idempotency_key': idempotencyKey,
        'sale': {'id': entityId},
      };
  return SyncEnvelope(
    operationId: 'outbox-1',
    idempotencyKey: idempotencyKey,
    operationType: operationType,
    entityId: entityId,
    organizationId: 'org-1',
    terminalId: 'terminal-1',
    baseVersion: 1,
    payloadJson: jsonEncode(body),
  );
}

Map<String, dynamic> _acceptedReceipt({
  String idempotencyKey = 'sale-key',
  String entityId = 'sale-1',
}) => {
  'accepted': true,
  'duplicate': false,
  'operation_id': 'op-1',
  'operation_type': 'confirm_sale',
  'entity_id': entityId,
  'idempotency_key': idempotencyKey,
  'remote_version': 1,
  'applied_at': '2026-11-27T00:00:00Z',
};

void main() {
  group('SupabaseConfig', () {
    test('normalises trailing slashes and the default HTTPS port', () {
      final config = SupabaseConfig(
        url: 'https://qkvwvaykkblpgzabvtkx.supabase.co:443/',
        anonKey: 'sb_publishable_synthetic',
        environment: SupabaseEnvironment.staging,
      );
      expect(
        config.baseUrl.toString(),
        'https://qkvwvaykkblpgzabvtkx.supabase.co',
      );
    });

    test('rejects non https URLs and empty keys', () {
      expect(
        () => SupabaseConfig(
          url: 'qkvwvaykkblpgzabvtkx.supabase.co',
          anonKey: 'key',
          environment: SupabaseEnvironment.staging,
        ),
        throwsArgumentError,
      );
      expect(
        () => SupabaseConfig(
          url: 'https://qkvwvaykkblpgzabvtkx.supabase.co',
          anonKey: ' ',
          environment: SupabaseEnvironment.staging,
        ),
        throwsArgumentError,
      );
    });

    test('returns null when compile-time values are absent', () {
      expect(SupabaseConfig.fromEnvironment(), isNull);
    });
  });

  group('SupabaseRpcInvoker', () {
    late HttpServer server;
    late SupabaseRpcInvoker invoker;
    final requests = <HttpRequest>[];
    final bodies = <String>[];

    setUp(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      requests.clear();
      bodies.clear();
      invoker = SupabaseRpcInvoker.forTesting(
        baseUrl: Uri.parse('http://127.0.0.1:${server.port}'),
        anonKey: 'anon-key',
        accessTokenProvider: () async => 'user-token',
      );
    });

    tearDown(() async {
      invoker.close();
      await server.close(force: true);
    });

    test('posts the wrapped payload with auth headers', () async {
      server.listen((request) async {
        requests.add(request);
        bodies.add(await utf8.decoder.bind(request).join());
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode(_acceptedReceipt()));
        await request.response.close();
      });

      final response = await invoker.invoke('rpc_confirm_sale', {
        'idempotency_key': 'sale-key',
      });

      expect(response['accepted'], isTrue);
      expect(requests.single.method, 'POST');
      expect(requests.single.uri.path, '/rest/v1/rpc/rpc_confirm_sale');
      expect(requests.single.headers.value('apikey'), 'anon-key');
      expect(
        requests.single.headers.value(HttpHeaders.authorizationHeader),
        'Bearer user-token',
      );
      expect(jsonDecode(bodies.single), {
        'p_payload': {'idempotency_key': 'sale-key'},
      });
    });

    test('maps an expired token to a retryable auth error', () async {
      server.listen((request) async {
        request.response.statusCode = 401;
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode({
            'code': 'P0001',
            'message': 'JWT expired',
            'hint': 'AUTH_EXPIRED',
          }),
        );
        await request.response.close();
      });

      await expectLater(
        invoker.invoke('rpc_confirm_sale', const {}),
        throwsA(
          isA<RpcException>()
              .having((error) => error.code, 'code', 'AUTH_EXPIRED')
              .having((error) => error.retryable, 'retryable', isTrue),
        ),
      );
    });

    test('keeps server errors retryable and client errors terminal', () async {
      var status = 500;
      server.listen((request) async {
        request.response.statusCode = status;
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode({'message': 'failure'}));
        await request.response.close();
      });

      await expectLater(
        invoker.invoke('rpc_confirm_sale', const {}),
        throwsA(
          isA<RpcException>()
              .having((error) => error.statusCode, 'statusCode', 500)
              .having((error) => error.retryable, 'retryable', isTrue),
        ),
      );

      status = 400;
      await expectLater(
        invoker.invoke('rpc_confirm_sale', const {}),
        throwsA(
          isA<RpcException>()
              .having((error) => error.statusCode, 'statusCode', 400)
              .having((error) => error.retryable, 'retryable', isFalse),
        ),
      );
    });

    test('refuses to call without an access token', () async {
      final unauthenticated = SupabaseRpcInvoker.forTesting(
        baseUrl: Uri.parse('http://127.0.0.1:${server.port}'),
        anonKey: 'anon-key',
        accessTokenProvider: () async => null,
      );
      addTearDown(unauthenticated.close);

      await expectLater(
        unauthenticated.invoke('rpc_confirm_sale', const {}),
        throwsA(
          isA<RpcException>()
              .having((error) => error.code, 'code', 'AUTH_REQUIRED')
              .having((error) => error.retryable, 'retryable', isTrue),
        ),
      );
    });

    test('rejects an invalid RPC name before any network call', () async {
      await expectLater(
        invoker.invoke('rpc_confirm_sale; drop table sales', const {}),
        throwsArgumentError,
      );
      expect(requests, isEmpty);
    });

    test('production transport is built from a validated config', () {
      final config = SupabaseConfig(
        url: 'https://qkvwvaykkblpgzabvtkx.supabase.co',
        anonKey: 'sb_publishable_synthetic',
        environment: SupabaseEnvironment.staging,
      );
      final production = SupabaseRpcInvoker.fromConfig(
        config: config,
        accessTokenProvider: () async => 'user-token',
      );
      addTearDown(production.close);

      expect(production.baseUrl, config.baseUrl);
      expect(production.baseUrl.scheme, 'https');
    });

    test('test-only constructor refuses non-loopback hosts', () {
      for (final url in [
        'http://example.com',
        'https://sqgjtcfjkoolpcoyyqph.supabase.co',
        'http://10.0.0.5',
      ]) {
        expect(
          () => SupabaseRpcInvoker.forTesting(
            baseUrl: Uri.parse(url),
            anonKey: 'anon-key',
            accessTokenProvider: () async => 'user-token',
          ),
          throwsArgumentError,
          reason: 'URL "$url" must not reach a remote host',
        );
      }
    });

    test('test-only constructor refuses non-http schemes', () {
      expect(
        () => SupabaseRpcInvoker.forTesting(
          baseUrl: Uri.parse('ftp://127.0.0.1'),
          anonKey: 'anon-key',
          accessTokenProvider: () async => 'user-token',
        ),
        throwsArgumentError,
      );
    });
  });

  group('SupabaseSyncTransport', () {
    test('maps confirm_sale and builds a correlated receipt', () async {
      final invoker = _FakeInvoker((function, payload) async {
        expect(function, 'rpc_confirm_sale');
        expect(payload['idempotency_key'], 'sale-key');
        return _acceptedReceipt();
      });
      final transport = SupabaseSyncTransport(invoker: invoker);

      final result = await transport.send(_saleEnvelope());

      expect(result.receipt, isNotNull);
      final receipt = result.receipt!;
      expect(receipt.accepted, isTrue);
      expect(receipt.operationId, 'op-1');
      expect(receipt.operationType, 'confirm_sale');
      expect(receipt.entityId, 'sale-1');
      expect(receipt.idempotencyKey, 'sale-key');
      expect(receipt.remoteVersion, 1);
      expect(invoker.calls, hasLength(1));
    });

    test('turns a commercial rejection into a retained conflict', () async {
      final invoker = _FakeInvoker(
        (function, payload) async => {
          'accepted': false,
          'code': 'PRICE_CHANGED',
          'message': 'Precio vigente 350 distinto al enviado 1',
          'operation_id': 'op-1',
          'idempotency_key': 'sale-key',
        },
      );
      final transport = SupabaseSyncTransport(invoker: invoker);

      final result = await transport.send(_saleEnvelope());

      expect(result.receipt, isNull);
      expect(result.conflict, isNotNull);
      final conflict = result.conflict!;
      expect(conflict.type, ConflictType.staleCatalogVersion);
      expect(conflict.remoteValue, 'PRICE_CHANGED');
      expect(conflict.idempotencyKey, 'sale-key');
      expect(conflict.operationId, 'outbox-1');
      expect(conflict.message, contains('Precio vigente'));
    });

    test('maps terminal conflict codes to specific conflict types', () async {
      Future<ConflictType> typeFor(String code) async {
        final transport = SupabaseSyncTransport(
          invoker: _FakeInvoker(
            (function, payload) async => {
              'accepted': false,
              'code': code,
              'message': 'conflict',
            },
          ),
        );
        final result = await transport.send(_saleEnvelope());
        return result.conflict!.type;
      }

      expect(await typeFor('INSUFFICIENT_STOCK'), ConflictType.stockMismatch);
      expect(
        await typeFor('CASH_SESSION_INVALID'),
        ConflictType.closedCashSession,
      );
      expect(await typeFor('TERMINAL_INVALID'), ConflictType.revokedTerminal);
    });

    test('does not send operations without a published RPC contract', () async {
      final invoker = _FakeInvoker(
        (function, payload) async => throw StateError('must not be called'),
      );
      final transport = SupabaseSyncTransport(invoker: invoker);

      final result = await transport.send(
        _saleEnvelope(operationType: 'configure_local_workspace'),
      );

      expect(invoker.calls, isEmpty);
      expect(result.receipt, isNull);
      expect(result.error!.code, 'OPERATION_UNSUPPORTED');
      expect(result.error!.retryable, isFalse);
    });

    test('adapts adjust_inventory payload to inventory.v1 and keeps balance entity', () async {
      final invoker = _FakeInvoker((function, payload) async {
        expect(function, 'rpc_adjust_inventory');
        expect(payload, {
          'schema_version': 'inventory.v1',
          'idempotency_key': 'inventory-adjust:movement-1',
          'warehouse_id': 'wh-1',
          'variant_id': 'var-1',
          'quantity_delta_minor': '-2',
          'reason': 'Rotura',
          'terminal_id': 'terminal-1',
        });
        return {
          'accepted': true,
          'duplicate': false,
          'operation_id': 'op-inv',
          'operation_type': 'adjust_inventory',
          'entity_id': 'balance-1',
          'idempotency_key': 'inventory-adjust:movement-1',
          'remote_version': 4,
        };
      });
      final transport = SupabaseSyncTransport(invoker: invoker);
      final envelope = SyncEnvelope(
        operationId: 'outbox-inv',
        idempotencyKey: 'inventory-adjust:movement-1',
        operationType: 'adjust_inventory',
        entityId: 'balance-1',
        organizationId: 'org-1',
        terminalId: 'terminal-1',
        baseVersion: 3,
        payloadJson: jsonEncode({
          'schema_version': 'inventory.v1',
          'idempotency_key': 'inventory-adjust:movement-1',
          'movement_id': 'movement-1',
          'warehouse_id': 'wh-1',
          'variant_id': 'var-1',
          'terminal_id': 'terminal-1',
          'quantity_delta_minor': '-2',
          'quantity_delta': '-2',
          'reason': 'Rotura',
        }),
      );

      final result = await transport.send(envelope);

      expect(result.receipt, isNotNull);
      expect(result.receipt!.operationType, 'adjust_inventory');
      expect(result.receipt!.entityId, 'balance-1');
      expect(result.receipt!.remoteVersion, 4);
      expect(invoker.calls, hasLength(1));
    });

    test('rejects invalid adjust_inventory payload before RPC call', () async {
      final invoker = _FakeInvoker(
        (function, payload) async => throw StateError('must not be called'),
      );
      final transport = SupabaseSyncTransport(invoker: invoker);
      final result = await transport.send(
        SyncEnvelope(
          operationId: 'outbox-inv-bad',
          idempotencyKey: 'inventory-adjust:movement-2',
          operationType: 'adjust_inventory',
          entityId: 'balance-1',
          organizationId: 'org-1',
          terminalId: 'terminal-1',
          baseVersion: 1,
          payloadJson: jsonEncode({
            'idempotency_key': 'inventory-adjust:movement-2',
            'warehouse_id': 'wh-1',
            'variant_id': 'var-1',
            'quantity_delta_minor': '0',
            'reason': 'x',
          }),
        ),
      );
      expect(result.error!.code, 'PAYLOAD_INVALID');
      expect(invoker.calls, isEmpty);
    });
    test(
      'adapts close_cash_session payload to the cash.v1 RPC contract',
      () async {
        final invoker = _FakeInvoker((function, payload) async {
          expect(function, 'rpc_close_cash_session');
          expect(payload, {
            'schema_version': 'cash.v1',
            'idempotency_key': 'close-cash:session-1',
            'cash_session_id': 'session-1',
            'closing_minor': {'usd_minor': '1200'},
          });
          return {
            'accepted': true,
            'duplicate': false,
            'operation_id': 'op-close',
            'operation_type': 'close_cash_session',
            'entity_id': 'session-1',
            'idempotency_key': 'close-cash:session-1',
            'remote_version': 1,
          };
        });
        final transport = SupabaseSyncTransport(invoker: invoker);
        final envelope = SyncEnvelope(
          operationId: 'outbox-close',
          idempotencyKey: 'close-cash:session-1',
          operationType: 'close_cash_session',
          entityId: 'session-1',
          organizationId: 'org-1',
          terminalId: 'terminal-1',
          baseVersion: 2,
          payloadJson: jsonEncode({
            'cash_session_id': 'session-1',
            'expected_usd_minor': '1000',
            'counted_usd_minor': '1200',
            'difference_usd_minor': '200',
          }),
        );

        final result = await transport.send(envelope);

        expect(result.receipt, isNotNull);
        expect(result.receipt!.entityId, 'session-1');
        expect(result.receipt!.operationType, 'close_cash_session');
        expect(result.receipt!.idempotencyKey, 'close-cash:session-1');
        expect(result.receipt!.remoteVersion, 1);
        expect(invoker.calls, hasLength(1));
      },
    );

    test(
      'rejects close_cash_session payloads with mismatched session or amount',
      () async {
        final invoker = _FakeInvoker(
          (function, payload) async => throw StateError('must not be called'),
        );
        final transport = SupabaseSyncTransport(invoker: invoker);
        SyncEnvelope closeEnvelope(Map<String, dynamic> payload) =>
            SyncEnvelope(
              operationId: 'outbox-close',
              idempotencyKey: 'close-cash:session-1',
              operationType: 'close_cash_session',
              entityId: 'session-1',
              organizationId: 'org-1',
              terminalId: 'terminal-1',
              baseVersion: 2,
              payloadJson: jsonEncode(payload),
            );

        final wrongSession = await transport.send(
          closeEnvelope({
            'cash_session_id': 'other-session',
            'counted_usd_minor': '1200',
          }),
        );
        expect(wrongSession.error!.code, 'PAYLOAD_MISMATCH');

        final badAmount = await transport.send(
          closeEnvelope({
            'cash_session_id': 'session-1',
            'counted_usd_minor': 'not-a-number',
          }),
        );
        expect(badAmount.error!.code, 'PAYLOAD_INVALID');
        expect(invoker.calls, isEmpty);
      },
    );

    test('rejects a receipt without operation or entity', () async {
      final invoker = _FakeInvoker(
        (function, payload) async => {
          'accepted': true,
          'idempotency_key': 'sale-key',
          'entity_id': 'sale-1',
          'remote_version': 1,
        },
      );
      final transport = SupabaseSyncTransport(invoker: invoker);

      final result = await transport.send(_saleEnvelope());

      expect(result.receipt, isNull);
      expect(result.error!.code, 'RECEIPT_INVALID');
      expect(result.error!.retryable, isFalse);
    });

    test(
      'rejects a payload whose key or sale does not match the outbox',
      () async {
        final invoker = _FakeInvoker(
          (function, payload) async => _acceptedReceipt(),
        );
        final transport = SupabaseSyncTransport(invoker: invoker);

        final wrongKey = await transport.send(
          _saleEnvelope(
            payload: {
              'idempotency_key': 'another-key',
              'sale': {'id': 'sale-1'},
            },
          ),
        );
        expect(wrongKey.error!.code, 'PAYLOAD_MISMATCH');

        final wrongSale = await transport.send(
          _saleEnvelope(
            payload: {
              'idempotency_key': 'sale-key',
              'sale': {'id': 'another-sale'},
            },
          ),
        );
        expect(wrongSale.error!.code, 'PAYLOAD_MISMATCH');
        expect(invoker.calls, isEmpty);
      },
    );

    test(
      'adapts open_cash_session to cash.v1 with the client session id',
      () async {
        final invoker = _FakeInvoker((function, payload) async {
          expect(function, 'rpc_open_cash_session');
          expect(payload, {
            'schema_version': 'cash.v1',
            'idempotency_key': 'open-cash:session-1',
            'cash_session_id': 'session-1',
            'cash_register_id': 'register-1',
            'terminal_id': 'terminal-1',
            'opening_minor': {'usd_minor': '10000'},
          });
          return {
            'accepted': true,
            'duplicate': false,
            'operation_id': 'op-open-cash',
            'operation_type': 'open_cash_session',
            'entity_id': 'session-1',
            'idempotency_key': 'open-cash:session-1',
            'remote_version': 1,
          };
        });
        final transport = SupabaseSyncTransport(invoker: invoker);
        final result = await transport.send(
          SyncEnvelope(
            operationId: 'outbox-open-cash',
            idempotencyKey: 'open-cash:session-1',
            operationType: 'open_cash_session',
            entityId: 'session-1',
            organizationId: 'org-1',
            terminalId: 'terminal-1',
            baseVersion: 1,
            payloadJson: jsonEncode({
              'cash_session_id': 'session-1',
              'cash_register_id': 'register-1',
              'opening_usd_minor': '10000',
            }),
          ),
        );

        expect(result.receipt, isNotNull);
        expect(result.receipt!.entityId, 'session-1');
        expect(result.receipt!.operationType, 'open_cash_session');
        expect(invoker.calls, hasLength(1));
      },
    );

    test(
      'adapts open_dining_session to dining.v1 with the client session id',
      () async {
        final invoker = _FakeInvoker((function, payload) async {
          expect(function, 'rpc_open_dining_session');
          expect(payload, {
            'schema_version': 'dining.v1',
            'idempotency_key': 'dining-session:open:session-1',
            'dining_session_id': 'session-1',
            'dining_table_id': 'table-1',
            'terminal_id': 'terminal-1',
          });
          return {
            'accepted': true,
            'duplicate': false,
            'operation_id': 'op-open-dining',
            'operation_type': 'open_dining_session',
            'entity_id': 'session-1',
            'idempotency_key': 'dining-session:open:session-1',
            'remote_version': 1,
          };
        });
        final transport = SupabaseSyncTransport(invoker: invoker);
        final result = await transport.send(
          SyncEnvelope(
            operationId: 'outbox-open-dining',
            idempotencyKey: 'dining-session:open:session-1',
            operationType: 'open_dining_session',
            entityId: 'session-1',
            organizationId: 'org-1',
            terminalId: 'terminal-1',
            baseVersion: 1,
            payloadJson: jsonEncode({
              'id': 'session-1',
              'dining_table_id': 'table-1',
            }),
          ),
        );

        expect(result.receipt, isNotNull);
        expect(result.receipt!.entityId, 'session-1');
        expect(result.receipt!.operationType, 'open_dining_session');
      },
    );

    test(
      'adapts add_dining_session_item and normalizes the remote alias',
      () async {
        final invoker = _FakeInvoker((function, payload) async {
          expect(function, 'rpc_add_dining_item');
          expect(payload, {
            'schema_version': 'dining.v1',
            'idempotency_key': 'dining-item:add:item-1',
            'dining_session_item_id': 'item-1',
            'dining_session_id': 'dining-1',
            'variant_id': 'variant-1',
            'quantity': '2',
          });
          return {
            'accepted': true,
            'duplicate': false,
            'operation_id': 'op-add-item',
            'operation_type': 'add_dining_item',
            'entity_id': 'item-1',
            'idempotency_key': 'dining-item:add:item-1',
            'remote_version': 1,
          };
        });
        final transport = SupabaseSyncTransport(invoker: invoker);
        final result = await transport.send(
          SyncEnvelope(
            operationId: 'outbox-add-item',
            idempotencyKey: 'dining-item:add:item-1',
            operationType: 'add_dining_session_item',
            entityId: 'item-1',
            organizationId: 'org-1',
            terminalId: 'terminal-1',
            baseVersion: 1,
            payloadJson: jsonEncode({
              'id': 'item-1',
              'dining_session_id': 'dining-1',
              'variant_id': 'variant-1',
              'quantity': '2',
            }),
          ),
        );

        expect(result.receipt, isNotNull);
        expect(result.receipt!.entityId, 'item-1');
        expect(result.receipt!.operationType, 'add_dining_session_item');
      },
    );

    test(
      'adapts send_production_order and normalizes the remote alias',
      () async {
        final invoker = _FakeInvoker((function, payload) async {
          expect(function, 'rpc_send_production');
          expect(payload, {
            'schema_version': 'production.v1',
            'idempotency_key': 'production-order:send:order-1',
            'production_order_id': 'order-1',
            'dining_session_id': 'dining-1',
            'station': 'KITCHEN',
          });
          return {
            'accepted': true,
            'duplicate': false,
            'operation_id': 'op-send',
            'operation_type': 'send_production',
            'entity_id': 'order-1',
            'idempotency_key': 'production-order:send:order-1',
            'remote_version': 1,
          };
        });
        final transport = SupabaseSyncTransport(invoker: invoker);
        final result = await transport.send(
          SyncEnvelope(
            operationId: 'outbox-send',
            idempotencyKey: 'production-order:send:order-1',
            operationType: 'send_production_order',
            entityId: 'order-1',
            organizationId: 'org-1',
            terminalId: 'terminal-1',
            baseVersion: 1,
            payloadJson: jsonEncode({
              'id': 'order-1',
              'dining_session_id': 'dining-1',
              'station': 'KITCHEN',
              'item_ids': ['item-1'],
            }),
          ),
        );

        expect(result.receipt, isNotNull);
        expect(result.receipt!.entityId, 'order-1');
        expect(result.receipt!.operationType, 'send_production_order');
      },
    );

    test(
      'adapts update_production_order and normalizes the remote alias',
      () async {
        final invoker = _FakeInvoker((function, payload) async {
          expect(function, 'rpc_update_production_status');
          expect(payload, {
            'schema_version': 'production.v1',
            'idempotency_key': 'production-order:status:order-1:PREPARING',
            'production_order_id': 'order-1',
            'status': 'PREPARING',
          });
          return {
            'accepted': true,
            'duplicate': false,
            'operation_id': 'op-update-prod',
            'operation_type': 'update_production_status',
            'entity_id': 'order-1',
            'idempotency_key': 'production-order:status:order-1:PREPARING',
            'remote_version': 1,
          };
        });
        final transport = SupabaseSyncTransport(invoker: invoker);
        final result = await transport.send(
          SyncEnvelope(
            operationId: 'outbox-update-prod',
            idempotencyKey: 'production-order:status:order-1:PREPARING',
            operationType: 'update_production_order',
            entityId: 'order-1',
            organizationId: 'org-1',
            terminalId: 'terminal-1',
            baseVersion: 1,
            payloadJson: jsonEncode({'id': 'order-1', 'status': 'preparing'}),
          ),
        );

        expect(result.receipt, isNotNull);
        expect(result.receipt!.entityId, 'order-1');
        expect(result.receipt!.operationType, 'update_production_order');
      },
    );

    test(
      'rejects client-id adapter mismatches and foreign receipt types',
      () async {
        final invoker = _FakeInvoker(
          (function, payload) async => throw StateError('must not be called'),
        );
        final transport = SupabaseSyncTransport(invoker: invoker);

        final wrongCash = await transport.send(
          SyncEnvelope(
            operationId: 'outbox-open-cash',
            idempotencyKey: 'open-cash:session-1',
            operationType: 'open_cash_session',
            entityId: 'session-1',
            organizationId: 'org-1',
            terminalId: 'terminal-1',
            baseVersion: 1,
            payloadJson: jsonEncode({
              'cash_session_id': 'other-session',
              'cash_register_id': 'register-1',
              'opening_usd_minor': '10000',
            }),
          ),
        );
        expect(wrongCash.error!.code, 'PAYLOAD_MISMATCH');

        final badDining = await transport.send(
          SyncEnvelope(
            operationId: 'outbox-open-dining',
            idempotencyKey: 'dining-session:open:session-1',
            operationType: 'open_dining_session',
            entityId: 'session-1',
            organizationId: 'org-1',
            terminalId: 'terminal-1',
            baseVersion: 1,
            payloadJson: jsonEncode({'id': 'session-1', 'dining_table_id': ''}),
          ),
        );
        expect(badDining.error!.code, 'PAYLOAD_INVALID');

        final badItem = await transport.send(
          SyncEnvelope(
            operationId: 'outbox-add-item',
            idempotencyKey: 'dining-item:add:item-1',
            operationType: 'add_dining_session_item',
            entityId: 'item-1',
            organizationId: 'org-1',
            terminalId: 'terminal-1',
            baseVersion: 1,
            payloadJson: jsonEncode({
              'id': 'other-item',
              'dining_session_id': 'dining-1',
              'variant_id': 'variant-1',
              'quantity': '2',
            }),
          ),
        );
        expect(badItem.error!.code, 'PAYLOAD_MISMATCH');

        final badProduction = await transport.send(
          SyncEnvelope(
            operationId: 'outbox-send',
            idempotencyKey: 'production-order:send:order-1',
            operationType: 'send_production_order',
            entityId: 'order-1',
            organizationId: 'org-1',
            terminalId: 'terminal-1',
            baseVersion: 1,
            payloadJson: jsonEncode({
              'id': 'order-1',
              'dining_session_id': 'dining-1',
              'station': 'UNKNOWN',
            }),
          ),
        );
        expect(badProduction.error!.code, 'PAYLOAD_INVALID');

        final badStatus = await transport.send(
          SyncEnvelope(
            operationId: 'outbox-update-prod',
            idempotencyKey: 'production-order:status:order-1:PREPARING',
            operationType: 'update_production_order',
            entityId: 'order-1',
            organizationId: 'org-1',
            terminalId: 'terminal-1',
            baseVersion: 1,
            payloadJson: jsonEncode({'id': 'order-1', 'status': 'UNKNOWN'}),
          ),
        );
        expect(badStatus.error!.code, 'PAYLOAD_INVALID');

        final foreignReceipt = SupabaseSyncTransport(
          invoker: _FakeInvoker(
            (function, payload) async => {
              'accepted': true,
              'operation_id': 'op-send',
              'operation_type': 'confirm_sale',
              'entity_id': 'order-1',
              'idempotency_key': 'production-order:send:order-1',
              'remote_version': 1,
            },
          ),
        );
        final foreignResult = await foreignReceipt.send(
          SyncEnvelope(
            operationId: 'outbox-send',
            idempotencyKey: 'production-order:send:order-1',
            operationType: 'send_production_order',
            entityId: 'order-1',
            organizationId: 'org-1',
            terminalId: 'terminal-1',
            baseVersion: 1,
            payloadJson: jsonEncode({
              'id': 'order-1',
              'dining_session_id': 'dining-1',
              'station': 'KITCHEN',
            }),
          ),
        );
        expect(foreignResult.receipt, isNull);
        expect(foreignResult.error!.code, 'RECEIPT_INVALID');
        expect(invoker.calls, isEmpty);
      },
    );

    test('propagates RPC errors with their retry decision', () async {
      final transport = SupabaseSyncTransport(
        invoker: _FakeInvoker(
          (function, payload) async => throw const RpcException(
            'NETWORK_TIMEOUT',
            'timeout',
            retryable: true,
          ),
        ),
      );

      final result = await transport.send(_saleEnvelope());

      expect(result.error!.code, 'NETWORK_TIMEOUT');
      expect(result.error!.retryable, isTrue);
    });
  });
}
