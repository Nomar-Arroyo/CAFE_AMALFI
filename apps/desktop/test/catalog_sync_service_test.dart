import 'package:amalfi_pos_desktop/services/catalog_sync_service.dart';
import 'package:amalfi_pos_desktop/services/rpc_invoker.dart';
import 'package:data_local/data_local.dart';
import 'package:flutter_test/flutter_test.dart';

const _organizationId = 'organization-test';
const _branchId = 'branch-test';
const _terminalId = 'terminal-test';

class _FakeInvoker implements RpcInvoker {
  _FakeInvoker(this._handler);

  final Future<Map<String, dynamic>> Function(
    String function,
    Map<String, dynamic> payload,
  ) _handler;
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

Future<LocalDatabase> _openWorkspace() async {
  final database = await LocalDatabase.openInMemory();
  database.createLocalWorkspace(
    const LocalWorkspaceInput(
      organizationId: _organizationId,
      organizationName: 'Test Organization',
      branchId: _branchId,
      branchName: 'Test Branch',
      terminalId: _terminalId,
      terminalName: 'Terminal 1',
      profileId: 'profile-test',
      profileName: 'Administrator',
      profilePin: '1234',
      warehouseId: 'warehouse-test',
      warehouseName: 'Main Warehouse',
      cashRegisterId: 'register-test',
      cashRegisterName: 'Register 1',
    ),
  );
  return database;
}

Map<String, dynamic> _response({String cursor = 'cursor-1'}) => {
      'organization_id': _organizationId,
      'cursor': cursor,
      'server_time': '2026-12-16T10:00:00Z',
      'categories': [
        {
          'id': 'cat-1',
          'organization_id': _organizationId,
          'parent_id': null,
          'name': 'Bebidas',
          'sort_order': 1,
          'active': true,
          'created_at': '2026-12-16T09:00:00+00:00',
          'updated_at': '2026-12-16T09:00:00+00:00',
          'version': 1,
          'deleted_at': null,
        },
      ],
      'products': [
        {
          'id': 'prod-1',
          'organization_id': _organizationId,
          'category_id': 'cat-1',
          'sku': 'CAF-001',
          'name': 'Café Americano',
          'description': null,
          'base_currency': 'USD',
          'price_minor': 250,
          'cost_minor': 100,
          'offline_sellable': true,
          'fulfillment_station': 'BAR',
          'is_synthetic': false,
          'active': true,
          'created_at': '2026-12-16T09:00:00+00:00',
          'updated_at': '2026-12-16T09:00:00+00:00',
          'version': 1,
          'deleted_at': null,
        },
      ],
      'variants': [
        {
          'id': 'var-1',
          'organization_id': _organizationId,
          'product_id': 'prod-1',
          'sku': 'CAF-001',
          'name': 'Default',
          'price_minor': 250,
          'cost_minor': 100,
          'active': true,
          'created_at': '2026-12-16T09:00:00+00:00',
          'updated_at': '2026-12-16T09:00:00+00:00',
          'version': 1,
          'deleted_at': null,
        },
      ],
      'modifiers': <Object>[],
      'tables': <Object>[],
      'exchange_rates': <Object>[],
    };

void main() {
  test('pulls catalog without cursor first and stores the returned cursor',
      () async {
    final database = await _openWorkspace();
    addTearDown(database.close);
    final invoker = _FakeInvoker((function, payload) async {
      expect(function, 'rpc_pull_catalog');
      return _response();
    });
    final service = CatalogSyncService(database: database, invoker: invoker);

    final summary = await service.pull();

    expect(invoker.calls, hasLength(1));
    expect(invoker.calls.first.payload, isEmpty);
    expect(summary.categories, 1);
    expect(summary.products, 1);
    expect(summary.variants, 1);
    expect(summary.cursor, 'cursor-1');
    expect(
      database.outbox.getCursor(
        terminalId: _terminalId,
        stream: CatalogSyncService.cursorStream,
      ),
      'cursor-1',
    );
    expect(database.getCatalogProducts().single.name, 'Café Americano');
  });

  test('sends the stored cursor on the next pull', () async {
    final database = await _openWorkspace();
    addTearDown(database.close);
    var call = 0;
    final invoker = _FakeInvoker((function, payload) async {
      call++;
      return _response(cursor: 'cursor-$call');
    });
    final service = CatalogSyncService(database: database, invoker: invoker);

    await service.pull();
    final second = await service.pull();

    expect(invoker.calls.last.payload, {'since': 'cursor-1'});
    expect(second.cursor, 'cursor-2');
  });

  test('does not advance the cursor when applying the snapshot fails',
      () async {
    final database = await _openWorkspace();
    addTearDown(database.close);
    final invoker = _FakeInvoker((function, payload) async => {
          ..._response(),
          'organization_id': 'other-organization',
        });
    final service = CatalogSyncService(database: database, invoker: invoker);

    await expectLater(service.pull(), throwsStateError);
    expect(
      database.outbox.getCursor(
        terminalId: _terminalId,
        stream: CatalogSyncService.cursorStream,
      ),
      isNull,
    );
  });

  test('returns empty summary when no workspace is configured', () async {
    final database = await LocalDatabase.openInMemory();
    addTearDown(database.close);
    final invoker = _FakeInvoker(
      (function, payload) async => throw StateError('must not be called'),
    );
    final service = CatalogSyncService(database: database, invoker: invoker);

    final summary = await service.pull();

    expect(summary.isEmpty, isTrue);
    expect(invoker.calls, isEmpty);
  });
}
