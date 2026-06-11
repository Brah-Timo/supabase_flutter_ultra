import 'package:flutter/material.dart';
import 'package:supabase_flutter_ultra/supabase_flutter_ultra.dart';

/// Displays real-time sync status, network state, and queue metrics.
///
/// A useful debug / status screen to include in your app's settings or drawer.
class SyncStatusScreen extends StatefulWidget {
  const SyncStatusScreen({super.key});

  @override
  State<SyncStatusScreen> createState() => _SyncStatusScreenState();
}

class _SyncStatusScreenState extends State<SyncStatusScreen> {
  late final UltraClient _ultra;

  @override
  void initState() {
    super.initState();
    _ultra = SupabaseUltra.instance.client;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Sync Status'),
        actions: [
          IconButton(
            icon: const Icon(Icons.sync),
            onPressed: () => _ultra.forceSync(),
            tooltip: 'Force Sync',
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _buildNetworkCard(),
          const SizedBox(height: 12),
          _buildSyncCard(),
          const SizedBox(height: 12),
          _buildQueueCard(),
          const SizedBox(height: 12),
          _buildActionsCard(),
        ],
      ),
    );
  }

  Widget _buildNetworkCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Network', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 12),
            StreamBuilder<NetworkState>(
              stream: _ultra.networkStateStream,
              builder: (context, snap) {
                final state = snap.data ?? NetworkState.online;
                return _StatusRow(
                  icon: state.isOnline ? Icons.wifi : Icons.wifi_off,
                  iconColor: state.isOnline ? Colors.green : Colors.red,
                  label: state.label,
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSyncCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Sync Engine', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 12),
            StreamBuilder<SyncState>(
              stream: _ultra.syncStateStream,
              builder: (context, snap) {
                final state = snap.data ?? SyncState.initial;
                return Column(
                  children: [
                    _StatusRow(
                      icon: _iconForStatus(state.status),
                      iconColor: _colorForStatus(state.status),
                      label: state.status.name,
                    ),
                    if (state.lastSyncAt != null) ...[
                      const SizedBox(height: 4),
                      _StatusRow(
                        icon: Icons.access_time,
                        iconColor: Colors.grey,
                        label:
                            'Last sync: ${_formatTime(state.lastSyncAt!)}',
                      ),
                    ],
                    if (state.operationsProcessed > 0) ...[
                      const SizedBox(height: 4),
                      _StatusRow(
                        icon: Icons.check_circle_outline,
                        iconColor: Colors.green,
                        label:
                            '${state.operationsProcessed} operations replayed',
                      ),
                    ],
                    if (state.conflictsDetected > 0) ...[
                      const SizedBox(height: 4),
                      _StatusRow(
                        icon: Icons.merge_type,
                        iconColor: Colors.orange,
                        label:
                            '${state.conflictsResolved}/${state.conflictsDetected} conflicts resolved',
                      ),
                    ],
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildQueueCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Offline Queue', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 12),
            StreamBuilder<int>(
              stream: _ultra.pendingOperationsCount,
              builder: (context, snap) {
                final count = snap.data ?? 0;
                return _StatusRow(
                  icon: count > 0
                      ? Icons.pending_actions
                      : Icons.check_circle,
                  iconColor: count > 0 ? Colors.orange : Colors.green,
                  label: count > 0
                      ? '$count operations waiting to sync'
                      : 'Queue empty — all synced',
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildActionsCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Actions', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: () => _ultra.forceSync(),
                  icon: const Icon(Icons.sync),
                  label: const Text('Force Sync'),
                ),
                OutlinedButton.icon(
                  onPressed: () async {
                    await _ultra.clearCache();
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Cache cleared')),
                      );
                    }
                  },
                  icon: const Icon(Icons.delete_sweep),
                  label: const Text('Clear Cache'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  // ─────────────────── Helpers ─────────────────────────────────────────────

  IconData _iconForStatus(SyncStatus status) {
    switch (status) {
      case SyncStatus.idle:
        return Icons.hourglass_empty;
      case SyncStatus.syncing:
        return Icons.sync;
      case SyncStatus.completed:
        return Icons.check_circle;
      case SyncStatus.completedWithErrors:
        return Icons.warning;
      case SyncStatus.offline:
        return Icons.wifi_off;
      case SyncStatus.error:
        return Icons.error;
    }
  }

  Color _colorForStatus(SyncStatus status) {
    switch (status) {
      case SyncStatus.completed:
        return Colors.green;
      case SyncStatus.syncing:
        return Colors.blue;
      case SyncStatus.offline:
        return Colors.grey;
      case SyncStatus.error:
      case SyncStatus.completedWithErrors:
        return Colors.red;
      default:
        return Colors.grey;
    }
  }

  String _formatTime(DateTime dt) {
    final now = DateTime.now();
    final diff = now.difference(dt);
    if (diff.inSeconds < 60) return 'just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    return '${diff.inDays}d ago';
  }
}

class _StatusRow extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String label;

  const _StatusRow({
    required this.icon,
    required this.iconColor,
    required this.label,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, color: iconColor, size: 18),
        const SizedBox(width: 8),
        Expanded(child: Text(label)),
      ],
    );
  }
}
