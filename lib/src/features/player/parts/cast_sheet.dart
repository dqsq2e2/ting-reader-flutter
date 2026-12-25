part of '../mini_player.dart';

class _CastSheet extends StatefulWidget {
  const _CastSheet({required this.app, required this.player});
  final AppState app;
  final PlayerState player;

  @override
  State<_CastSheet> createState() => _CastSheetState();
}

class _CastSheetState extends State<_CastSheet> {
  List<({String id, String name})> devices = [];
  bool busy = true;
  bool failed = false;
  String? sentTo;

  @override
  void initState() {
    super.initState();
    unawaited(_discover());
  }

  Future<void> _discover() async {
    setState(() {
      busy = true;
      failed = false;
    });
    try {
      final response = await widget.app.api.get('/api/v1/dlna/devices');
      if (!mounted) return;
      devices = [
        for (final item in response.data as List<dynamic>)
          if (item case {'id': String id, 'name': String name})
            (id: id, name: name),
      ];
    } catch (_) {
      failed = true;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _send(({String id, String name}) device, String action) async {
    final player = widget.player;
    final chapter = player.currentChapter;
    if (busy || chapter == null) return;
    setState(() {
      busy = true;
      failed = false;
    });
    try {
      await widget.app.api.post('/api/v1/dlna/control', data: {
        'device': device.id,
        'action': action,
        'chapter_id': chapter.id,
        'position': player.currentTime.floor().clamp(0, 0xffffffff),
      });
      if ((action == 'cast' || action == 'play') &&
          player.currentChapter?.id == chapter.id &&
          player.isPlaying) {
        await player.pause();
      }
      sentTo = device.name;
    } catch (_) {
      failed = true;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final status = failed
        ? context.localeText(
            '操作失败，请检查设备连接后重试。', 'Check the connection and try again.')
        : devices.isEmpty
            ? context.localeText('未找到设备。请确认音箱支持 DLNA，与服务器在同一局域网，且允许组播。',
                'No devices found. Check DLNA support and multicast on the server’s local network.')
            : sentTo != null
                ? context.localeText(
                    '已向 $sentTo 发送指令。', 'Command sent to $sentTo.')
                : context.localeText('点设备名称投放当前章节。部分设备仅支持从头播放。',
                    'Tap a device to cast this chapter. Some devices only play from the beginning.');
    return SafeArea(
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.all(16),
        children: [
          Row(
            children: [
              Expanded(
                child: Text(context.localeText('投放到 DLNA 设备', 'Cast to DLNA'),
                    style: Theme.of(context).textTheme.titleMedium),
              ),
              IconButton(
                icon: const Icon(Icons.refresh_rounded),
                tooltip: context.localeText('重新扫描', 'Rescan'),
                onPressed: busy ? null : _discover,
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (busy) const LinearProgressIndicator() else Text(status),
          for (final device in devices)
            ListTile(
              contentPadding: EdgeInsets.zero,
              enabled: !busy,
              title: Text(device.name,
                  maxLines: 2, overflow: TextOverflow.ellipsis),
              onTap: () => _send(device, 'cast'),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                for (final (action, icon, label) in [
                  ('play', Icons.play_arrow, context.localeText('播放', 'Play')),
                  ('pause', Icons.pause, context.localeText('暂停', 'Pause')),
                  ('stop', Icons.stop, context.localeText('停止', 'Stop')),
                ])
                  IconButton(
                      icon: Icon(icon),
                      tooltip: label,
                      onPressed: busy ? null : () => _send(device, action)),
              ]),
            ),
        ],
      ),
    );
  }
}
