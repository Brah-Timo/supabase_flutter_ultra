import 'package:flutter/material.dart';
import 'package:supabase_flutter_ultra/supabase_flutter_ultra.dart';
import '../models/todo.dart';

/// Full-featured Todo screen demonstrating offline-first CRUD operations.
///
/// - Reads use [CacheStrategy.cacheFirstThenNetwork] — UI loads instantly.
/// - Writes work offline — queued and replayed on reconnect.
/// - Sync status badge shows pending operations count.
class TodoScreen extends StatefulWidget {
  const TodoScreen({super.key});

  @override
  State<TodoScreen> createState() => _TodoScreenState();
}

class _TodoScreenState extends State<TodoScreen> {
  late final UltraClient _ultra;
  List<Todo> _todos = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _ultra = SupabaseUltra.instance.client;
    _loadTodos();
    _subscribeToRealtime();
  }

  // ─────────────────── Data Loading ────────────────────────────────────────

  Future<void> _loadTodos() async {
    setState(() => _loading = true);
    try {
      final rows = await _ultra
          .ultra('todos')
          .select('id, title, done, updated_at')
          .order('created_at', ascending: false)
          .limit(100)
          .fetch();

      setState(() {
        _todos = rows.map(Todo.fromMap).toList();
        _error = null;
        _loading = false;
      });
    } catch (e) {
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  // ─────────────────── Realtime ─────────────────────────────────────────────

  UltraChannelSubscription? _subscription;

  void _subscribeToRealtime() {
    _subscription = _ultra.realtime
        .channel('todos')
        .onAll((_) => _loadTodos()) // reload on any change
        .listen();
  }

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }

  // ─────────────────── CRUD ─────────────────────────────────────────────────

  Future<void> _addTodo(String title) async {
    await _ultra.ultra('todos').insert({
      'title': title,
      'done': false,
    });
    await _loadTodos();
  }

  Future<void> _toggleTodo(Todo todo) async {
    await _ultra.ultra('todos').update(
      {'id': todo.id, 'done': !todo.done},
      matchColumn: 'id',
      matchValue: todo.id,
    );
    await _loadTodos();
  }

  Future<void> _deleteTodo(String id) async {
    await _ultra.ultra('todos').delete(id: id);
    await _loadTodos();
  }

  // ─────────────────── UI ───────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Ultra Todos'),
        actions: [
          // Pending operations badge
          StreamBuilder<int>(
            stream: _ultra.pendingOperationsCount,
            builder: (context, snap) {
              final count = snap.data ?? 0;
              return count > 0
                  ? _PendingBadge(count: count)
                  : const SizedBox.shrink();
            },
          ),

          // Network status indicator
          StreamBuilder<NetworkState>(
            stream: _ultra.networkStateStream,
            builder: (context, snap) {
              final state = snap.data ?? NetworkState.online;
              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Icon(
                  state.isOnline ? Icons.wifi : Icons.wifi_off,
                  color: state.isOnline ? Colors.green : Colors.red,
                ),
              );
            },
          ),

          // Sync button
          StreamBuilder<SyncState>(
            stream: _ultra.syncStateStream,
            builder: (context, snap) {
              final syncing = snap.data?.isSyncing ?? false;
              return IconButton(
                icon: syncing
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.sync),
                onPressed: syncing ? null : () => _ultra.forceSync(),
                tooltip: 'Sync now',
              );
            },
          ),
        ],
      ),
      body: _buildBody(),
      floatingActionButton: FloatingActionButton(
        onPressed: _showAddDialog,
        child: const Icon(Icons.add),
      ),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_error != null) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.error_outline, color: Colors.red, size: 48),
            const SizedBox(height: 8),
            Text(_error!, style: const TextStyle(color: Colors.red)),
            TextButton(
              onPressed: _loadTodos,
              child: const Text('Retry'),
            ),
          ],
        ),
      );
    }

    if (_todos.isEmpty) {
      return const Center(
        child: Text('No todos yet. Tap + to add one!'),
      );
    }

    return RefreshIndicator(
      onRefresh: _loadTodos,
      child: ListView.builder(
        itemCount: _todos.length,
        itemBuilder: (context, index) {
          final todo = _todos[index];
          return Dismissible(
            key: ValueKey(todo.id),
            direction: DismissDirection.endToStart,
            background: Container(
              color: Colors.red,
              alignment: Alignment.centerRight,
              padding: const EdgeInsets.only(right: 16),
              child: const Icon(Icons.delete, color: Colors.white),
            ),
            onDismissed: (_) => _deleteTodo(todo.id),
            child: ListTile(
              leading: Checkbox(
                value: todo.done,
                onChanged: (_) => _toggleTodo(todo),
              ),
              title: Text(
                todo.title,
                style: todo.done
                    ? const TextStyle(decoration: TextDecoration.lineThrough)
                    : null,
              ),
              subtitle: todo.isSynced
                  ? null
                  : const Text(
                      '⏳ Pending sync',
                      style: TextStyle(
                          color: Colors.orange, fontSize: 11),
                    ),
            ),
          );
        },
      ),
    );
  }

  void _showAddDialog() {
    final controller = TextEditingController();
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Add Todo'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'What needs to be done?'),
          onSubmitted: (_) {
            Navigator.pop(context);
            if (controller.text.trim().isNotEmpty) {
              _addTodo(controller.text.trim());
            }
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              Navigator.pop(context);
              if (controller.text.trim().isNotEmpty) {
                _addTodo(controller.text.trim());
              }
            },
            child: const Text('Add'),
          ),
        ],
      ),
    );
  }
}

// ─────────────────── Widgets ─────────────────────────────────────────────────

class _PendingBadge extends StatelessWidget {
  final int count;
  const _PendingBadge({required this.count});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          color: Colors.orange,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(
          '$count pending',
          style: const TextStyle(
            color: Colors.white,
            fontSize: 11,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
    );
  }
}
