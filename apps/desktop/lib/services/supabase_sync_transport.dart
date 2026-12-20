import 'dart:async';
import 'dart:convert';

import 'package:core_sync/core_sync.dart';

import 'rpc_invoker.dart';

/// Maps local outbox operations to backend RPC contracts.
///
/// Mapped (idempotency/receipt correlatable, safe to mark SYNCED):
/// - `confirm_sale` -> `rpc_confirm_sale` (sale.v1, local payload matches).
/// - `close_cash_session` -> `rpc_close_cash_session` (cash.v1 adapted; receipt.entity_id == local cash_session_id).
/// - `adjust_inventory` -> `rpc_adjust_inventory` (inventory.v1 adapted; outbox entity_id == inventory_balance id == receipt.entity_id).
///
/// Explicitly NOT mapped (never marked SYNCED; OPERATION_UNSUPPORTED):
/// - `open_cash_session`: RPC exists (cash.v1) but backend generates server cash_session id;
///   local outbox entity is local session id => receipt/entity correlation mismatch risk.
/// - `configure_local_workspace`: local-only operation, no remote RPC.
/// - `upsert_dining_table`, `remove_dining_session_item`, `generate_local_precuenta`,
///   `close_empty_dining_session`: no 1:1 published RPC contract in current migrations.
/// - `open_dining_session`, `add_dining_session_item`, `send_production_order`,
///   `update_production_order`: RPC exists but IDs/payload are not 1:1 correlatable
///   (server-generated IDs / shape differences). Requires adapter + remote-id reconciliation.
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
  };

  @override
  Future<SyncTransportResult> send(SyncEnvelope envelope) async {
    final function = _functionByOperation[envelope.operationType];
    if (function == null) {
      return SyncTransportResult(
        error: SyncError(
          code: 'OPERATION_UNSUPPORTED',
          message: 'No hay contrato remoto publicado para '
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
          message: 'Tiempo de espera agotado al sincronizar '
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
        message: 'El payload local de ${envelope.operationType} no es un objeto',
        retryable: false,
      );
    }
    if (envelope.operationType == 'close_cash_session') {
      return _closeCashSessionPayload(envelope, decoded);
    }
    if (envelope.operationType == 'adjust_inventory') {
      return _adjustInventoryPayload(envelope, decoded);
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

  /// Adapts the local `adjust_inventory` outbox payload to the published
  /// `rpc_adjust_inventory` contract (`inventory.v1`).
  /// Receipt entity is the inventory balance (not the local movement id).
  Object _adjustInventoryPayload(
    SyncEnvelope envelope,
    Map<String, dynamic> decoded,
  ) {
    final idempotencyKey = decoded['idempotency_key'];
    if (idempotencyKey is! String || idempotencyKey != envelope.idempotencyKey) {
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
    if (warehouseId is! String || warehouseId.isEmpty || variantId is! String || variantId.isEmpty) {
      return SyncError(code: 'PAYLOAD_INVALID', message: 'El ajuste de inventario no incluye almacén/variante válidos', retryable: false);
    }
    if (qty is! String || int.tryParse(qty) == null || qty == '0') {
      return SyncError(code: 'PAYLOAD_INVALID', message: 'quantity_delta_minor debe ser entero no cero en unidades menores', retryable: false);
    }
    if (reason is! String || reason.trim().isEmpty) {
      return SyncError(code: 'PAYLOAD_INVALID', message: 'El ajuste de inventario requiere motivo', retryable: false);
    }
    if (terminalId != null && terminalId is! String) {
      return SyncError(code: 'PAYLOAD_INVALID', message: 'terminal_id inválido en ajuste de inventario', retryable: false);
    }
    return <String, dynamic>{
      'schema_version': 'inventory.v1',
      'idempotency_key': envelope.idempotencyKey,
      'warehouse_id': warehouseId,
      'variant_id': variantId,
      'quantity_delta_minor': qty,
      'reason': reason.trim(),
      if (terminalId is String && terminalId.isNotEmpty) 'terminal_id': terminalId,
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
        message: 'La sesión de caja del payload no coincide con la entidad en '
            'outbox',
        retryable: false,
      );
    }
    if (counted is! String ||
        counted.trim().isEmpty ||
        int.tryParse(counted) == null) {
      return SyncError(
        code: 'PAYLOAD_INVALID',
        message: 'El conteo de cierre de caja no es un entero en unidades '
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
    return SyncReceipt(
      idempotencyKey: idempotencyKey,
      operationId: operationId,
      operationType: operationType as String?,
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
