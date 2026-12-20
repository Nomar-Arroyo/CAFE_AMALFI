import 'package:data_local/data_local.dart';
import 'package:test/test.dart';

const _organizationId = 'organization-test';
const _branchId = 'branch-test';
const _terminalId = 'terminal-test';
const _profileId = 'profile-test';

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
      profileId: _profileId,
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

Map<String, dynamic> _snapshot({
  String organizationId = _organizationId,
  int productPrice = 250,
  String tableStatus = 'FREE',
}) =>
    {
      'organization_id': organizationId,
      'cursor': '2026-12-16T10:00:00.000Z',
      'categories': [
        {
          'id': 'cat-parent',
          'organization_id': organizationId,
          'parent_id': null,
          'name': 'Bebidas',
          'sort_order': 1,
          'active': true,
          'beta_origin_id': null,
          'created_at': '2026-12-16T09:00:00+00:00',
          'updated_at': '2026-12-16T09:00:00+00:00',
          'version': 1,
          'deleted_at': null,
        },
        {
          'id': 'cat-child',
          'organization_id': organizationId,
          'parent_id': 'cat-parent',
          'name': 'Cafés',
          'sort_order': 2,
          'active': true,
          'beta_origin_id': null,
          'created_at': '2026-12-16T09:00:00+00:00',
          'updated_at': '2026-12-16T09:00:00+00:00',
          'version': 1,
          'deleted_at': null,
        },
      ],
      'products': [
        {
          'id': 'prod-1',
          'organization_id': organizationId,
          'category_id': 'cat-child',
          'sku': 'CAF-001',
          'name': 'Café Americano',
          'description': 'Café negro',
          'base_currency': 'USD',
          'price_minor': productPrice,
          'cost_minor': 100,
          'offline_sellable': true,
          'fulfillment_station': 'BAR',
          'is_synthetic': false,
          'active': true,
          'beta_origin_id': null,
          'created_at': '2026-12-16T09:00:00+00:00',
          'updated_at': '2026-12-16T09:00:00+00:00',
          'version': 1,
          'deleted_at': null,
        },
      ],
      'variants': [
        {
          'id': 'var-1',
          'organization_id': organizationId,
          'product_id': 'prod-1',
          'sku': 'CAF-001',
          'name': 'Default',
          'price_minor': productPrice,
          'cost_minor': 100,
          'active': true,
          'beta_origin_id': null,
          'created_at': '2026-12-16T09:00:00+00:00',
          'updated_at': '2026-12-16T09:00:00+00:00',
          'version': 1,
          'deleted_at': null,
        },
      ],
      'modifiers': [
        {
          'id': 'mod-1',
          'organization_id': organizationId,
          'product_id': 'prod-1',
          'group_name': 'Extras',
          'name': 'Extra de café',
          'price_delta_minor': 100,
          'min_select': 0,
          'max_select': 2,
          'active': true,
          'created_at': '2026-12-16T09:00:00+00:00',
          'updated_at': '2026-12-16T09:00:00+00:00',
          'version': 1,
          'deleted_at': null,
        },
      ],
      'tables': [
        {
          'id': 'table-1',
          'organization_id': organizationId,
          'branch_id': _branchId,
          'name': 'Mesa 1',
          'capacity': 4,
          'status': tableStatus,
          'active': true,
          'sort_order': 1,
          'created_at': '2026-12-16T09:00:00+00:00',
          'updated_at': '2026-12-16T09:00:00+00:00',
          'version': 1,
        },
      ],
      'exchange_rates': [
        {
          'id': 'rate-1',
          'organization_id': organizationId,
          'base_currency': 'USD',
          'quote_currency': 'VES',
          'rate_numerator': 36,
          'rate_denominator': 1,
          'rate_minor_units': 3600,
          'effective_from': '2026-12-16T00:00:00+00:00',
          'effective_to': null,
          'source': 'manual',
          'source_reference': 'test',
          'created_at': '2026-12-16T00:00:00+00:00',
          'created_by': _profileId,
        },
      ],
    };

void main() {
  group('catalog snapshot', () {
    test('applies categories, products, variants, modifiers, tables and rates',
        () async {
      final database = await _openWorkspace();
      addTearDown(database.close);

      final counts = database.applyCatalogSnapshot(_snapshot());

      expect(counts, {
        'categories': 2,
        'products': 1,
        'variants': 1,
        'modifiers': 1,
        'tables': 1,
        'exchange_rates': 1,
      });
      final child = database.database.select(
        "SELECT parent_id FROM categories WHERE id = 'cat-child'",
      );
      expect(child.first['parent_id'], 'cat-parent');
      final products = database.getCatalogProducts();
      expect(products, hasLength(1));
      expect(products.first.name, 'Café Americano');
      expect(products.first.priceMinor, '250');
      expect(products.first.categoryName, 'Cafés');
      expect(products.first.fulfillmentStation, 'BAR');
      final modifier = database.database.select(
        "SELECT price_delta_minor, max_select FROM product_modifiers WHERE id = 'mod-1'",
      );
      expect(modifier.first['price_delta_minor'], '100');
      expect(modifier.first['max_select'], 2);
      final table = database.database.select(
        "SELECT name, capacity, status FROM dining_tables WHERE id = 'table-1'",
      );
      expect(table.first['name'], 'Mesa 1');
      expect(table.first['capacity'], 4);
      expect(table.first['status'], 'FREE');
      final rate = database.database.select(
        "SELECT rate_numerator, rate_minor_units FROM exchange_rates WHERE id = 'rate-1'",
      );
      expect(rate.first['rate_numerator'], '36');
      expect(rate.first['rate_minor_units'], '3600');
    });

    test('is idempotent, updates changed rows and preserves table status',
        () async {
      final database = await _openWorkspace();
      addTearDown(database.close);
      database.applyCatalogSnapshot(_snapshot());
      database.database.execute(
        "UPDATE dining_tables SET status = 'OCCUPIED' WHERE id = 'table-1'",
      );

      final counts = database.applyCatalogSnapshot(
        _snapshot(productPrice: 300, tableStatus: 'RESERVED'),
      );

      expect(counts['products'], 1);
      expect(database.getCatalogProducts().first.priceMinor, '300');
      final table = database.database.select(
        "SELECT status FROM dining_tables WHERE id = 'table-1'",
      );
      expect(table.first['status'], 'OCCUPIED');
      final productCount = database.database
          .select('SELECT COUNT(*) AS value FROM products')
          .first['value'];
      expect(productCount, 1);
    });

    test('keeps only tables belonging to the selected terminal branch',
        () async {
      final database = await _openWorkspace();
      addTearDown(database.close);
      final snapshot = _snapshot();
      snapshot['tables'] = <dynamic>[
        ...(snapshot['tables'] as List),
        {
          ...Map<String, dynamic>.from(
              (snapshot['tables'] as List).first as Map),
          'id': 'table-other',
          'branch_id': 'other-authorized-branch',
        },
      ];

      final counts =
          database.applyCatalogSnapshot(snapshot, cursorStream: 'catalog');

      expect(counts['tables'], 1);
      expect(
          database.database.select('SELECT id FROM dining_tables').single['id'],
          'table-1');
      expect(
          database.outbox.getCursor(terminalId: _terminalId, stream: 'catalog'),
          snapshot['cursor']);
    });

    test('nulls optional category references missing from an incremental delta',
        () async {
      final database = await _openWorkspace();
      addTearDown(database.close);
      final snapshot = _snapshot();
      (snapshot['products'] as List).first['category_id'] = 'cat-unknown';

      final counts = database.applyCatalogSnapshot(snapshot);

      expect(counts['variants'], 1);
      final product = database.database.select(
        "SELECT category_id FROM products WHERE id = 'prod-1'",
      );
      expect(product.first['category_id'], isNull);
    });

    for (final field in ['variants', 'modifiers']) {
      test('rejects an orphan $field reference and rolls back all rows',
          () async {
        final database = await _openWorkspace();
        addTearDown(database.close);
        final snapshot = _snapshot();
        (snapshot[field] as List).first['product_id'] = 'prod-unknown';

        expect(() => database.applyCatalogSnapshot(snapshot),
            throwsFormatException);
        expect(database.getCatalogProducts(), isEmpty);
        expect(database.database.select('SELECT * FROM categories'), isEmpty);
      });
    }

    final malformed = <String, void Function(Map<String, dynamic>)>{
      'missing list': (s) => s.remove('products'),
      'non-object row': (s) =>
          s['products'] = <dynamic>[...(s['products'] as List), 'invalid'],
      'missing row id': (s) => (s['products'] as List).first.remove('id'),
      'blank row id': (s) => (s['products'] as List).first['id'] = ' ',
      'missing organization': (s) =>
          (s['products'] as List).first.remove('organization_id'),
      'missing name': (s) => (s['products'] as List).first.remove('name'),
      'missing price': (s) =>
          (s['products'] as List).first.remove('price_minor'),
      'fractional price': (s) =>
          (s['products'] as List).first['price_minor'] = 2.5,
      'invalid price': (s) =>
          (s['products'] as List).first['price_minor'] = 'abc',
      'negative cost': (s) => (s['products'] as List).first['cost_minor'] = -1,
      'missing currency': (s) =>
          (s['products'] as List).first.remove('base_currency'),
      'invalid date': (s) =>
          (s['products'] as List).first['updated_at'] = 'invalid',
      'invalid boolean': (s) =>
          (s['products'] as List).first['active'] = 'maybe',
      'zero denominator': (s) =>
          (s['exchange_rates'] as List).first['rate_denominator'] = 0,
      'missing table branch': (s) =>
          (s['tables'] as List).first.remove('branch_id'),
      'duplicate id': (s) => (s['products'] as List)
          .add(Map<String, dynamic>.from((s['products'] as List).first as Map)),
    };
    for (final entry in malformed.entries) {
      test('rejects ${entry.key} without changing catalog or cursor', () async {
        final database = await _openWorkspace();
        addTearDown(database.close);
        database.applyCatalogSnapshot(_snapshot(), cursorStream: 'catalog');
        final snapshot = _snapshot(productPrice: 999);
        snapshot['cursor'] = 'next-cursor';
        entry.value(snapshot);

        expect(
            () => database.applyCatalogSnapshot(snapshot,
                cursorStream: 'catalog'),
            throwsFormatException);
        expect(database.getCatalogProducts().single.priceMinor, '250');
        expect(
            database.outbox
                .getCursor(terminalId: _terminalId, stream: 'catalog'),
            '2026-12-16T10:00:00.000Z');
      });
    }

    test('cursor persistence failure rolls back catalog rows', () async {
      final database = await _openWorkspace();
      addTearDown(database.close);
      database.applyCatalogSnapshot(_snapshot(), cursorStream: 'catalog');
      database.database.execute(
          "CREATE TRIGGER reject_cursor BEFORE UPDATE ON sync_cursors BEGIN SELECT RAISE(ABORT, 'test cursor failure'); END");

      expect(
          () => database.applyCatalogSnapshot(_snapshot(productPrice: 999),
              cursorStream: 'catalog'),
          throwsA(isA<Exception>()));
      expect(database.getCatalogProducts().single.priceMinor, '250');
      expect(
          database.outbox.getCursor(terminalId: _terminalId, stream: 'catalog'),
          '2026-12-16T10:00:00.000Z');
    });

    test('rejects snapshots from another organization', () async {
      final database = await _openWorkspace();
      addTearDown(database.close);

      expect(
        () => database.applyCatalogSnapshot(
          _snapshot(organizationId: 'other-organization'),
        ),
        throwsStateError,
      );
      final productCount = database.database
          .select('SELECT COUNT(*) AS value FROM products')
          .first['value'];
      expect(productCount, 0);
    });
  });
}
