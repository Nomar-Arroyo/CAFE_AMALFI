import 'dart:async';
import 'dart:convert';

import 'package:core_sync/core_sync.dart';

import 'rpc_invoker.dart';

/// Maps local outbox operations to backend RPC contracts.
///
/// Mapped (idempotency/receipt correlatable, safe to mark SYNCED only after a
/// real receipt whose entity_id matches the local outbox entity):
/// - `confirm_sale` -> `rpc_confirm_sale` (sale.v1, local payload matches).
/// - `close_cash_session` -> `rpc_close_cash_session` (cash.v1 adapted; receipt.entity_id == local cash_session_id).
/// - `adjust_inventory` -> `rpc_adjust_inventory` (inventory.v1 adapted; outbox entity_id == inventory_balance id == receipt.entity_id).
/// - `open_cash_session` -> `rpc_open_cash_session` (cash.v1 adapted; sends local cash_session_id).
/// - `open_dining_session` -> `rpc_open_dining_session` (dining.v1 adapted; sends local dining_session_id).
/// - `add_dining_session_item` -> `rpc_add_dining_item` (dining.v1 adapted; sends local dining_session_item_id).
/// - `send_production_order` -> `rpc_send_production` (production.v1 adapted; sends local production_order_id).
/// - `update_production_order` -> `rpc_update_production_status` (production.v1 adapted; sends local production_order_id).
///
/// Explicitly NOT mapped (never marked SYNCED; OPERATION_UNSUPPORTED):
/// - `configure_local_workspace`: local-only operation, no remote RPC.
/// - `create_local_product`, `record_cash_movement`: no published remote contract.
/// - `upsert_dining_table`, `remove_dining_session_item`, `generate_local_precuenta`,
///   `close_empty_dining_session`: no 1:1 published RPC contract in current migrations.
class SupabaseSyncTransport implements SyncTransport {
  SupabaseSyncTransport({
    required this.invoker,
    Map<String, String>? functionByOperation,
  }) : _functionByOperation = Map.unmodifiable(
         functionByOperation ?? defaultFunctionByOperation,
       );

  final RpcInvoker invoker;
  final Map<String, String> _functionByOperation;

  static const defaultFunctionByOperation = {
    'confirm_sale': 'rpc_confirm_sale',
    'close_cash_session': 'rpc_close_cash_session',
    // adjust_inventory: payload adapted to inventory.v1. Local outbox entity is
    // the inventory_balance id because rpc_adjust_inventory receipt.entity_id is
    // the balance (server-generated movement ids are not correlatable locally).
    'adjust_inventory': 'rpc_adjust_inventory',
    'open_cash_session': 'rpc_open_cash_session',
    'open_dining_session': 'rpc_open_dining_session',
    'add_dining_session_item': 'rpc_add_dining_item',
    'send_production_order': 'rpc_send_production',
    'update_production_order': 'rpc_update_production_status',
  };

  /// Remote operation_type values emitted by existing RPCs whose names differ
  /// from the local outbox operation_type.
  static const _remoteOperationTypeAliases = {
    'add_dining_session_item': 'add_dining_item',
    'send_production_order': 'send_production',
    'update_production_order': 'update_production_status',
  };

  @override
  Future<SyncTransportResult> send(SyncEnvelope envelope) async {
    final function = _functionByOperation[envelope.operationType];
    if (function == null) {
      return SyncTransportResult(
        error: SyncError(
          code: 'OPERATION_UNSUPPORTED',
          message:
              'No hay contrato remoto publicado para '
              '${envelope.operationType}',
          retryable: false,
        ),
      );
    }

    final decodedPayload = _decodePayload(envelope);
    if (decodedPayload is SyncError) {
      return SyncTransportResult(error: decodedPayload);
    }
    final payload = decodedPayload as Map<String, dynamic>;

    try {
      final response = await invoker.invoke(function, payload);
      return _result(envelope, response);
    } on RpcException catch (error) {
      return SyncTransportResult(
        error: SyncError(
          code: error.code,
          message: error.message,
          retryable: error.retryable,
        ),
      );
    } on TimeoutException {
      return SyncTransportResult(
        error: SyncError(
          code: 'NETWORK_TIMEOUT',
          message:
              'Tiempo de espera agotado al sincronizar '
              '${envelope.operationType}',
          retryable: true,
        ),
      );
    } catch (error) {
      return SyncTransportResult(
        error: SyncError(
          code: 'REMOTE_UNAVAILABLE',
          message: 'Fallo remoto inesperado: $error',
          retryable: true,
        ),
      );
    }
  }

  Object _decodePayload(SyncEnvelope envelope) {
    final Object? decoded;
    try {
      decoded = jsonDecode(envelope.payloadJson);
    } on FormatException {
      return SyncError(
        code: 'PAYLOAD_INVALID',
        message: 'El payload local de ${envelope.operationType} no es JSON',
        retryable: false,
      );
    }
    if (decoded is! Map<String, dynamic>) {
      return SyncError(
        code: 'PAYLOAD_INVALID',
        message:
            'El payload local de ${envelope.operationType} no es un objeto',
        retryable: false,
      );
    }
    if (envelope.operationType == 'close_cash_session') {
      return _closeCashSessionPayload(envelope, decoded);
    }
    if (envelope.operationType == 'adjust_inventory') {
      return _adjustInventoryPayload(envelope, decoded);
    }
    if (envelope.operationType == 'open_cash_session') {
      return _openCashSessionPayload(envelope, decoded);
    }
    if (envelope.operationType == 'open_dining_session') {
      return _openDiningSessionPayload(envelope, decoded);
    }
    if (envelope.operationType == 'add_dining_session_item') {
      return _addDiningSessionItemPayload(envelope, decoded);
    }
    if (envelope.operationType == 'send_production_order') {
      return _sendProductionOrderPayload(envelope, decoded);
    }
    if (envelope.operationType == 'update_production_order') {
      return _updateProductionOrderPayload(envelope, decoded);
    }
    if (decoded['idempotency_key'] != envelope.idempotencyKey) {
      return SyncError(
        code: 'PAYLOAD_MISMATCH',
        message: 'La clave idempotente del payload no coincide con la outbox',
        retryable: false,
      );
    }
    if (envelope.operationType == 'confirm_sale') {
      final sale = decoded['sale'];
      if (sale is! Map || sale['id'] != envelope.entityId) {
        return SyncError(
          code: 'PAYLOAD_MISMATCH',
          message: 'La venta del payload no coincide con la entidad en outbox',
          retryable: false,
        );
      }
    }
    return decoded;
  }

  /// Adapts the local `open_cash_session` payload to `cash.v1`. The local
  /// outbox entity is the client-generated cash session id and is sent as
  /// `cash_session_id`, so the receipt entity_id must equal it.
  Object _openCashSessionPayload(
    SyncEnvelope envelope,
    Map<String, dynamic> decoded,
  ) {
    final sessionId = decoded['cash_session_id'];
    final registerId = decoded['cash_register_id'];
    final opening = decoded['opening_usd_minor'];
    if (sessionId is! String || sessionId != envelope.entityId) {
      return SyncError(
        code: 'PAYLOAD_MISMATCH',
        message:
            'La sesión de caja del payload no coincide con la entidad en '
            'outbox',
        retryable: false,
      );
    }
    if (registerId is! String || registerId.isEmpty) {
      return SyncError(
        code: 'PAYLOAD_INVALID',
        message: 'La apertura de caja no incluye cash_register_id válido',
        retryable: false,
      );
    }
    if (opening is! String ||
        int.tryParse(opening) == null ||
        int.parse(opening) < 0) {
      return SyncError(
        code: 'PAYLOAD_INVALID',
        message:
            'opening_usd_minor debe ser un entero no negativo en '
            'unidades menores',
        retryable: false,
      );
    }
    return <String, dynamic>{
      'schema_version': 'cash.v1',
      'idempotency_key': envelope.idempotencyKey,
      'cash_session_id': sessionId,
      'cash_register_id': registerId,
      'terminal_id': envelope.terminalId,
      'opening_minor': <String, dynamic>{'usd_minor': opening},
    };
  }

  /// Adapts the local `open_dining_session` payload to `dining.v1`. The local
  /// outbox entity is the client-generated dining session id.
  Object _openDiningSessionPayload(
    SyncEnvelope envelope,
    Map<String, dynamic> decoded,
  ) {
    final sessionId = decoded['id'];
    final tableId = decoded['dining_table_id'];
    if (sessionId is! String || sessionId != envelope.entityId) {
      return SyncError(
        code: 'PAYLOAD_MISMATCH',
        message:
            'La sesión de mesa del payload no coincide con la entidad en '
            'outbox',
        retryable: false,
      );
    }
    if (tableId is! String || tableId.isEmpty) {
      return SyncError(
        code: 'PAYLOAD_INVALID',
        message: 'La apertura de mesa no incluye dining_table_id válido',
        retryable: false,
      );
    }
    return <String, dynamic>{
      'schema_version': 'dining.v1',
      'idempotency_key': envelope.idempotencyKey,
      'dining_session_id': sessionId,
      'dining_table_id': tableId,
      'terminal_id': envelope.terminalId,
    };
  }

  /// Adapts the local `add_dining_session_item` payload to `dining.v1`. The
  /// local outbox entity is the client-generated dining session item id.
  Object _addDiningSessionItemPayload(
    SyncEnvelope envelope,
    Map<String, dynamic> decoded,
  ) {
    final itemId = decoded['id'];
    final sessionId = decoded['dining_session_id'];
    final variantId = decoded['variant_id'];
    final quantity = decoded['quantity'];
    final notes = decoded['notes'];
    if (itemId is! String || itemId != envelope.entityId) {
      return SyncError(
        code: 'PAYLOAD_MISMATCH',
        message:
            'La línea de mesa del payload no coincide con la entidad en '
            'outbox',
        retryable: false,
      );
    }
    if (sessionId is! String || sessionId.isEmpty) {
      return SyncError(
        code: 'PAYLOAD_INVALID',
        message: 'La línea de mesa no incluye dining_session_id válido',
        retryable: false,
      );
    }
    if (variantId is! String || variantId.isEmpty) {
      return SyncError(
        code: 'PAYLOAD_INVALID',
        message: 'La línea de mesa no incluye variant_id válido',
        retryable: false,
      );
    }
    final parsedQuantity = quantity is String
        ? BigInt.tryParse(quantity)
        : null;
    if (parsedQuantity == null || parsedQuantity <= BigInt.zero) {
      return SyncError(
        code: 'PAYLOAD_INVALID',
        message: 'La cantidad de la línea de mesa debe ser mayor que cero',
        retryable: false,
      );
    }
    if (notes != null && notes is! String) {
      return SyncError(
        code: 'PAYLOAD_INVALID',
        message: 'Las notas de la línea de mesa deben ser texto',
        retryable: false,
      );
    }
    final trimmedNotes = notes is String ? notes.trim() : '';
    return <String, dynamic>{
      'schema_version': 'dining.v1',
      'idempotency_key': envelope.idempotencyKey,
      'dining_session_item_id': itemId,
      'dining_session_id': sessionId,
      'variant_id': variantId,
      'quantity': quantity as String,
      if (trimmedNotes.isNotEmpty) 'notes': trimmedNotes,
    };
  }

  /// Adapts the local `send_production_order` payload to `production.v1`. The
  /// local outbox entity is the client-generated production order id.
  Object _sendProductionOrderPayload(
    SyncEnvelope envelope,
    Map<String, dynamic> decoded,
  ) {
    final orderId = decoded['id'];
    final sessionId = decoded['dining_session_id'];
    final station = decoded['station'];
    if (orderId is! String || orderId != envelope.entityId) {
      return SyncError(
        code: 'PAYLOAD_MISMATCH',
        message: 'La comanda del payload no coincide con la entidad en outbox',
        retryable: false,
      );
    }
    if (sessionId is! String || sessionId.isEmpty) {
      return SyncError(
        code: 'PAYLOAD_INVALID',
        message: 'La comanda no incluye dining_session_id válido',
        retryable: false,
      );
    }
    if (station is! String || (station != 'KITCHEN' && station != 'BAR')) {
      return SyncError(
        code: 'PAYLOAD_INVALID',
        message: 'La comanda no incluye una estación válida',
        retryable: false,
      );
    }
    return <String, dynamic>{
      'schema_version': 'production.v1',
      'idempotency_key': envelope.idempotencyKey,
      'production_order_id': orderId,
      'dining_session_id': sessionId,
      'station': station,
    };
  }

  /// Adapts the local `update_production_order` payload to `production.v1`.
  /// The local outbox entity is the client-generated production order id.
  Object _updateProductionOrderPayload(
    SyncEnvelope envelope,
    Map<String, dynamic> decoded,
  ) {
    final orderId = decoded['id'];
    final rawStatus = decoded['status'];
    if (orderId is! String || orderId != envelope.entityId) {
      return SyncError(
        code: 'PAYLOAD_MISMATCH',
        message: 'La comanda del payload no coincide con la entidad en outbox',
        retryable: false,
      );
    }
    final status = rawStatus is String ? rawStatus.toUpperCase() : '';
    const allowedStatuses = {
      'PENDING',
      'PREPARING',
      'READY',
      'DELIVERED',
      'CANCELLED',
    };
    if (!allowedStatuses.contains(status)) {
      return SyncError(
        code: 'PAYLOAD_INVALID',
        message: 'La comanda no incluye un estado válido',
        retryable: false,
      );
    }
    return <String, dynamic>{
      'schema_version': 'production.v1',
      'idempotency_key': envelope.idempotencyKey,
      'production_order_id': orderId,
      'status': status,
    };
  }

  /// Adapts the local `adjust_inventory` outbox payload to the published
  /// `rpc_adjust_inventory` contract (`inventory.v1`).
  /// Receipt entity is the inventory balance (not the local movement id).
  Object _adjustInventoryPayload(
    SyncEnvelope envelope,
    Map<String, dynamic> decoded,
  ) {
    final idempotencyKey = decoded['idempotency_key'];
    if (idempotencyKey is! String ||
        idempotencyKey != envelope.idempotencyKey) {
      return SyncError(
        code: 'PAYLOAD_MISMATCH',
        message: 'La clave idempotente del ajuste no coincide con la outbox',
        retryable: false,
      );
    }
    final warehouseId = decoded['warehouse_id'];
    final variantId = decoded['variant_id'];
    final terminalId = decoded['terminal_id'];
    final reason = decoded['reason'];
    final qty = decoded['quantity_delta_minor'] ?? decoded['quantity_delta'];
    if (warehouseId is! String ||
        warehouseId.isEmpty ||
        variantId is! String ||
        variantId.isEmpty) {
      return SyncError(
        code: 'PAYLOAD_INVALID',
        message: 'El ajuste de inventario no incluye almacén/variante válidos',
        retryable: false,
      );
    }
    if (qty is! String || int.tryParse(qty) == null || qty == '0') {
      return SyncError(
        code: 'PAYLOAD_INVALID',
        message:
            'quantity_delta_minor debe ser entero no cero en unidades menores',
        retryable: false,
      );
    }
    if (reason is! String || reason.trim().isEmpty) {
      return SyncError(
        code: 'PAYLOAD_INVALID',
        message: 'El ajuste de inventario requiere motivo',
        retryable: false,
      );
    }
    if (terminalId != null && terminalId is! String) {
      return SyncError(
        code: 'PAYLOAD_INVALID',
        message: 'terminal_id inválido en ajuste de inventario',
        retryable: false,
      );
    }
    return <String, dynamic>{
      'schema_version': 'inventory.v1',
      'idempotency_key': envelope.idempotencyKey,
      'warehouse_id': warehouseId,
      'variant_id': variantId,
      'quantity_delta_minor': qty,
      'reason': reason.trim(),
      if (terminalId is String && terminalId.isNotEmpty)
        'terminal_id': terminalId,
    };
  }

  /// Adapts the local `close_cash_session` outbox payload (which has no
  /// `schema_version`/`idempotency_key` and stores `counted_usd_minor`) to the
  /// published `rpc_close_cash_session` contract (`cash.v1`).
  Object _closeCashSessionPayload(
    SyncEnvelope envelope,
    Map<String, dynamic> decoded,
  ) {
    final sessionId = decoded['cash_session_id'];
    final counted = decoded['counted_usd_minor'];
    if (sessionId is! String || sessionId != envelope.entityId) {
      return SyncError(
        code: 'PAYLOAD_MISMATCH',
        message:
            'La sesión de caja del payload no coincide con la entidad en '
            'outbox',
        retryable: false,
      );
    }
    if (counted is! String ||
        counted.trim().isEmpty ||
        int.tryParse(counted) == null) {
      return SyncError(
        code: 'PAYLOAD_INVALID',
        message:
            'El conteo de cierre de caja no es un entero en unidades '
            'menores',
        retryable: false,
      );
    }
    return <String, dynamic>{
      'schema_version': 'cash.v1',
      'idempotency_key': envelope.idempotencyKey,
      'cash_session_id': sessionId,
      'closing_minor': <String, dynamic>{'usd_minor': counted},
    };
  }

  SyncTransportResult _result(
    SyncEnvelope envelope,
    Map<String, dynamic> response,
  ) {
    final accepted = response['accepted'];
    if (accepted == true) {
      final receiptResult = _receipt(envelope, response);
      if (receiptResult is SyncError) {
        return SyncTransportResult(error: receiptResult);
      }
      return SyncTransportResult(receipt: receiptResult as SyncReceipt);
    }
    if (accepted == false) {
      final code = response['code'];
      if (code is! String || code.trim().isEmpty) {
        return SyncTransportResult(
          error: const SyncError(
            code: 'CONFLICT_INVALID',
            message: 'El servidor rechazó la operación sin código de conflicto',
            retryable: false,
          ),
        );
      }
      final message = response['message'];
      return SyncTransportResult(
        conflict: SyncConflict(
          operationId: envelope.operationId,
          entityId: envelope.entityId,
          idempotencyKey: envelope.idempotencyKey,
          type: _conflictType(code.trim()),
          message: message is String && message.trim().isNotEmpty
              ? message.trim()
              : 'Conflicto remoto ${code.trim()}',
          localValue: 'base_version=${envelope.baseVersion}',
          remoteValue: code.trim(),
        ),
      );
    }
    return SyncTransportResult(
      error: const SyncError(
        code: 'RECEIPT_INVALID',
        message: 'La respuesta remota no declara accepted',
        retryable: false,
      ),
    );
  }

  Object _receipt(SyncEnvelope envelope, Map<String, dynamic> response) {
    final idempotencyKey = response['idempotency_key'];
    final operationId = response['operation_id'];
    final entityId = response['entity_id'];
    final remoteVersion = response['remote_version'];
    final operationType = response['operation_type'];
    if (idempotencyKey is! String ||
        idempotencyKey.trim().isEmpty ||
        operationId is! String ||
        operationId.trim().isEmpty ||
        entityId is! String ||
        entityId.trim().isEmpty ||
        remoteVersion is! num ||
        remoteVersion.toInt() < 0 ||
        (operationType != null && operationType is! String)) {
      return const SyncError(
        code: 'RECEIPT_INVALID',
        message: 'El recibo remoto no incluye operación, entidad ni versión',
        retryable: false,
      );
    }
    final remoteOperationType = operationType as String?;
    final expectedAlias = _remoteOperationTypeAliases[envelope.operationType];
    if (remoteOperationType != null &&
        remoteOperationType != envelope.operationType &&
        remoteOperationType != expectedAlias) {
      return const SyncError(
        code: 'RECEIPT_INVALID',
        message: 'El recibo remoto declara una operación distinta a la enviada',
        retryable: false,
      );
    }
    return SyncReceipt(
      idempotencyKey: idempotencyKey,
      operationId: operationId,
      operationType: remoteOperationType == null
          ? null
          : envelope.operationType,
      entityId: entityId,
      remoteVersion: remoteVersion.toInt(),
      accepted: true,
    );
  }

  static ConflictType _conflictType(String code) {
    const types = {
      'INSUFFICIENT_STOCK': ConflictType.stockMismatch,
      'CASH_SESSION_INVALID': ConflictType.closedCashSession,
      'TERMINAL_INVALID': ConflictType.revokedTerminal,
      'PRICE_CHANGED': ConflictType.staleCatalogVersion,
      'TOTAL_MISMATCH': ConflictType.staleCatalogVersion,
      'CURRENCY_MISMATCH': ConflictType.staleCatalogVersion,
      'PAYMENT_CURRENCY_MISMATCH': ConflictType.staleCatalogVersion,
      'ITEM_INVALID': ConflictType.staleCatalogVersion,
      'VARIANT_INVALID': ConflictType.staleCatalogVersion,
      'SCHEMA_VERSION_UNSUPPORTED': ConflictType.staleOperation,
      'STALE_VERSION': ConflictType.staleOperation,
      'VERSION_CONFLICT': ConflictType.staleOperation,
      'EXCHANGE_RATE_INVALID': ConflictType.expiredRate,
      'RATE_EXPIRED': ConflictType.expiredRate,
    };
    return types[code] ?? ConflictType.staleOperation;
  }
}
