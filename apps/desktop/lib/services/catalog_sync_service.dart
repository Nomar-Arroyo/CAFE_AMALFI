import 'package:data_local/data_local.dart';

import 'rpc_invoker.dart';

/// Result of one incremental catalog pull from `rpc_pull_catalog`.
class CatalogPullSummary {
  const CatalogPullSummary({
    required this.categories,
    required this.products,
    required this.variants,
    required this.modifiers,
    required this.tables,
    required this.exchangeRates,
    required this.cursor,
  });

  const CatalogPullSummary.empty()
    : categories = 0,
      products = 0,
      variants = 0,
      modifiers = 0,
      tables = 0,
      exchangeRates = 0,
      cursor = null;

  final int categories;
  final int products;
  final int variants;
  final int modifiers;
  final int tables;
  final int exchangeRates;
  final String? cursor;

  bool get isEmpty =>
      categories == 0 &&
      products == 0 &&
      variants == 0 &&
      modifiers == 0 &&
      tables == 0 &&
      exchangeRates == 0;

  int get total =>
      categories + products + variants + modifiers + tables + exchangeRates;

  @override
  String toString() =>
      'CatalogPullSummary(categories: $categories, products: $products, '
      'variants: $variants, modifiers: $modifiers, tables: $tables, '
      'exchangeRates: $exchangeRates)';
}

/// Downloads the organization catalog incrementally into the local SQLite
/// database using the cursor stored for the current terminal.
///
/// The cursor is only advanced after the snapshot has been applied
/// transactionally, so a failed download is retried from the previous cursor.
class CatalogSyncService {
  CatalogSyncService({required this.database, required this.invoker});

  static const cursorStream = 'catalog';

  final LocalDatabase database;
  final RpcInvoker invoker;

  Future<CatalogPullSummary>? _activePull;

  Future<CatalogPullSummary> pull() {
    final active = _activePull;
    if (active != null) return active;
    final pull = _pull().whenComplete(() => _activePull = null);
    _activePull = pull;
    return pull;
  }

  Future<CatalogPullSummary> _pull() async {
    final workspace = database.localWorkspace;
    if (workspace == null) {
      return const CatalogPullSummary.empty();
    }
    final since = database.outbox.getCursor(
      terminalId: workspace.terminalId,
      stream: cursorStream,
    );
    final response = await invoker.invoke('rpc_pull_catalog', {
      if (since != null && since.isNotEmpty) 'since': since,
    });
    final cursor = response['cursor'];
    if (cursor is! String || cursor.trim().isEmpty) {
      throw const FormatException('Catalog cursor is required');
    }
    final counts = database.applyCatalogSnapshot(
      response,
      cursorStream: cursorStream,
    );
    return CatalogPullSummary(
      categories: counts['categories'] ?? 0,
      products: counts['products'] ?? 0,
      variants: counts['variants'] ?? 0,
      modifiers: counts['modifiers'] ?? 0,
      tables: counts['tables'] ?? 0,
      exchangeRates: counts['exchange_rates'] ?? 0,
      cursor: cursor,
    );
  }
}
