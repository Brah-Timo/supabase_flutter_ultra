import 'package:supabase_flutter/supabase_flutter.dart';
import '../cache/cache_manager.dart';
import '../cache/cache_policy.dart';
import '../core/ultra_config.dart';
import '../network/connectivity_monitor.dart';
import '../queue/operation_queue.dart';
import 'query_interceptor.dart';

/// Wraps Supabase's [PostgrestFilterBuilder] and adds offline-aware reads.
///
/// This is the terminal builder in the query chain — it is returned by
/// filter methods (`.eq`, `.gt`, etc.) on [UltraQueryBuilder] and
/// exposes the final [fetch] method.
///
/// Write methods ([insert], [update], [delete], [upsert]) queue the
/// operation when offline.
class UltraFilterBuilder {
  final String _table;
  final SupabaseClient _supabase;
  final CacheManager _cacheManager;
  final OperationQueue _operationQueue;
  final ConnectivityMonitor _connectivityMonitor;
  final UltraConfig _config;

  // Query state accumulated so far
  final Map<String, dynamic> _filters;
  String? _select;
  int? _limit;
  String? _orderBy;
  bool _orderAscending = true;

  UltraFilterBuilder({
    required String table,
    required SupabaseClient supabase,
    required CacheManager cacheManager,
    required OperationQueue operationQueue,
    required ConnectivityMonitor connectivityMonitor,
    required UltraConfig config,
    required Map<String, dynamic> filters,
    String? select,
    int? limit,
    String? orderBy,
    bool orderAscending = true,
  })  : _table = table,
        _supabase = supabase,
        _cacheManager = cacheManager,
        _operationQueue = operationQueue,
        _connectivityMonitor = connectivityMonitor,
        _config = config,
        _filters = filters,
        _select = select,
        _limit = limit,
        _orderBy = orderBy,
        _orderAscending = orderAscending;

  // ─────────────────── Filter chainers ─────────────────────────────────────

  UltraFilterBuilder eq(String column, dynamic value) =>
      _addFilter(column, '=', value);

  UltraFilterBuilder neq(String column, dynamic value) =>
      _addFilter(column, '!=', value);

  UltraFilterBuilder gt(String column, dynamic value) =>
      _addFilter(column, '>', value);

  UltraFilterBuilder gte(String column, dynamic value) =>
      _addFilter(column, '>=', value);

  UltraFilterBuilder lt(String column, dynamic value) =>
      _addFilter(column, '<', value);

  UltraFilterBuilder lte(String column, dynamic value) =>
      _addFilter(column, '<=', value);

  UltraFilterBuilder like(String column, String pattern) =>
      _addFilter(column, 'like', pattern);

  UltraFilterBuilder ilike(String column, String pattern) =>
      _addFilter(column, 'ilike', pattern);

  UltraFilterBuilder inFilter(String column, List<dynamic> values) =>
      _addFilter(column, 'in', values);

  UltraFilterBuilder limit(int count) {
    _limit = count;
    return this;
  }

  UltraFilterBuilder order(String column, {bool ascending = true}) {
    _orderBy = column;
    _orderAscending = ascending;
    return this;
  }

  UltraFilterBuilder _addFilter(String column, String op, dynamic value) {
    _filters['$column:$op'] = value;
    return this;
  }

  // ─────────────────── Terminal: READ ──────────────────────────────────────

  /// Executes the query and returns the result rows.
  ///
  /// Applies the [CachePolicy] for this table. If offline, returns
  /// cached data when available.
  Future<List<Map<String, dynamic>>> fetch() async {
    final tableConfig = _config.configFor(_table);
    final policy = tableConfig.cachePolicy;

    final interceptor = QueryInterceptor(
      cacheManager: _cacheManager,
      connectivityMonitor: _connectivityMonitor,
    );

    final orderStr = _orderBy != null
        ? '$_orderBy.${_orderAscending ? 'asc' : 'desc'}'
        : null;

    final cacheKey = _cacheManager.buildCacheKey(
      _table,
      filters: _filters,
      select: _select,
      limit: _limit,
      orderBy: orderStr,
    );

    return interceptor.intercept(
      cacheKey: cacheKey,
      policy: policy,
      networkFetcher: () => _executeNetworkQuery(),
    );
  }

  Future<List<Map<String, dynamic>>> _executeNetworkQuery() async {
    // Use dynamic to allow reassignment through filter/transform builders
    dynamic query = _supabase.from(_table).select(_select ?? '*');

    // Apply filters
    _filters.forEach((keyOp, value) {
      final parts = keyOp.split(':');
      if (parts.length < 2) return;
      final column = parts[0];
      final op = parts[1];

      switch (op) {
        case '=':
          query = query.eq(column, value);
          break;
        case '!=':
          query = query.neq(column, value);
          break;
        case '>':
          query = query.gt(column, value);
          break;
        case '>=':
          query = query.gte(column, value);
          break;
        case '<':
          query = query.lt(column, value);
          break;
        case '<=':
          query = query.lte(column, value);
          break;
        case 'like':
          query = query.like(column, value as String);
          break;
        case 'ilike':
          query = query.ilike(column, value as String);
          break;
        case 'in':
          query = query.inFilter(column, value as List);
          break;
      }
    });

    if (_orderBy != null) {
      query = query.order(_orderBy!, ascending: _orderAscending);
    }

    if (_limit != null) {
      query = query.limit(_limit!);
    }

    final result = await query;
    return List<Map<String, dynamic>>.from(result as List);
  }
}
