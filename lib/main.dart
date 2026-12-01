import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
    systemNavigationBarColor: AppColors.background,
    systemNavigationBarIconBrightness: Brightness.light,
  ));
  runApp(const OnlinePingApp());
}

// ─────────────────────────── تم و رنگ‌ها ───────────────────────────

class AppColors {
  static const Color primary = Color(0xFF00D3A7);
  static const Color accent = Color(0xFF2F8BFF);
  static const Color background = Color(0xFF070C15);
  static const Color surface = Color(0xFF111A2B);
  static const Color border = Color(0xFF223252);
  static const Color text = Color(0xFFEDF3FF);
  static const Color muted = Color(0xFF8496B4);
  static const Color danger = Color(0xFFFF5470);
  static const Color ok = Color(0xFF34D399);
  static const Color warn = Color(0xFFFFB020);
}

ThemeData buildTheme() {
  final base = ThemeData(brightness: Brightness.dark, useMaterial3: true);
  return base.copyWith(
    scaffoldBackgroundColor: AppColors.background,
    colorScheme: const ColorScheme.dark(
      primary: AppColors.primary,
      surface: AppColors.surface,
      onSurface: AppColors.text,
    ),
    textTheme: GoogleFonts.vazirmatnTextTheme(base.textTheme).apply(
      bodyColor: AppColors.text,
      displayColor: AppColors.text,
    ),
  );
}

class OnlinePingApp extends StatelessWidget {
  const OnlinePingApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (_) => AppState()..init(),
      child: MaterialApp(
        title: 'onlineping',
        debugShowCheckedModeBanner: false,
        theme: buildTheme(),
        builder: (context, child) =>
            Directionality(textDirection: TextDirection.rtl, child: child!),
        home: const RootScreen(),
      ),
    );
  }
}

// ─────────────────────────── مدل سرور ───────────────────────────

class Server {
  final String id;
  final String name;
  final String host;
  final int port;
  final String protocol;
  final String raw;
  int? pingMs;

  Server({
    required this.id,
    required this.name,
    required this.host,
    required this.port,
    required this.protocol,
    required this.raw,
    this.pingMs,
  });

  bool get online => pingMs != null && pingMs! >= 0;

  String get flag {
    for (final r in name.runes) {
      if (r >= 0x1F1E6 && r <= 0x1F1FF) return String.fromCharCode(r);
    }
    return '';
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'host': host,
        'port': port,
        'protocol': protocol,
        'raw': raw,
      };

  factory Server.fromJson(Map<String, dynamic> j) => Server(
        id: j['id'] as String? ?? '',
        name: j['name'] as String? ?? '',
        host: j['host'] as String? ?? '',
        port: (j['port'] as num?)?.toInt() ?? 443,
        protocol: j['protocol'] as String? ?? '—',
        raw: j['raw'] as String? ?? '',
      );
}

// ─────────────────────────── وضعیت برنامه ───────────────────────────

enum ConnectStatus { off, connecting, on }

class AppState extends ChangeNotifier {
  static const String _kServers = 'op.servers';
  static const String _kSelected = 'op.selected';

  final List<Server> servers = [];
  final Set<String> pinging = {};
  String? selectedId;
  bool ready = false;
  bool busy = false;
  ConnectStatus status = ConnectStatus.off;
  DateTime? connectedAt;

  Server? get selected {
    if (servers.isEmpty) return null;
    for (final s in servers) {
      if (s.id == selectedId) return s;
    }
    return servers.first;
  }

  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kServers);
    if (raw != null && raw.isNotEmpty) {
      try {
        final list = jsonDecode(raw) as List;
        servers.clear();
        servers.addAll(list.map((e) => Server.fromJson(Map<String, dynamic>.from(e as Map))));
      } catch (_) {}
    }
    selectedId = prefs.getString(_kSelected);
    if (selectedId == null || !servers.any((s) => s.id == selectedId)) {
      selectedId = servers.isEmpty ? null : servers.first.id;
    }
    ready = true;
    notifyListeners();
    if (servers.isNotEmpty) pingAll();
  }

  Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kServers, jsonEncode(servers.map((s) => s.toJson()).toList()));
    if (selectedId != null) await prefs.setString(_kSelected, selectedId!);
  }

  Future<void> select(String id) async {
    selectedId = id;
    notifyListeners();
    await _save();
  }

  Future<void> remove(Server s) async {
    servers.removeWhere((x) => x.id == s.id);
    if (selectedId == s.id) selectedId = servers.isEmpty ? null : servers.first.id;
    notifyListeners();
    await _save();
  }

  Future<void> clearAll() async {
    servers.clear();
    selectedId = null;
    status = ConnectStatus.off;
    connectedAt = null;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kServers);
    await prefs.remove(_kSelected);
  }

  Future<void> pingOne(Server s) async {
    pinging.add(s.id);
    notifyListeners();
    final sw = Stopwatch()..start();
    int? result;
    Socket? sock;
    try {
      sock = await Socket.connect(s.host, s.port, timeout: const Duration(seconds: 3));
      sw.stop();
      result = sw.elapsedMilliseconds;
    } catch (_) {
      result = -1;
    } finally {
      sock?.destroy();
    }
    s.pingMs = result;
    pinging.remove(s.id);
    notifyListeners();
  }

  Future<void> pingAll() async {
    await Future.wait(servers.map(pingOne));
  }

  Future<void> toggleConnect() async {
    if (status == ConnectStatus.connecting) return;
    if (status == ConnectStatus.on) {
      status = ConnectStatus.off;
      connectedAt = null;
      notifyListeners();
      return;
    }
    final target = selected;
    if (target == null) return;
    status = ConnectStatus.connecting;
    notifyListeners();
    await pingOne(target);
    await Future.delayed(const Duration(milliseconds: 600));
    status = target.online ? ConnectStatus.on : ConnectStatus.off;
    connectedAt = status == ConnectStatus.on ? DateTime.now() : null;
    notifyListeners();
  }

  /// ورودی: لینک اشتراک، کانفیگ تکی، یا متن Base64
  /// خروجی: null یعنی موفق، در غیر این صورت متن خطا
  Future<String?> import(String input) async {
    busy = true;
    notifyListeners();
    try {
      var content = input.trim();
      if (content.isEmpty) return 'چیزی وارد نشده.';

      if (content.startsWith('http://') || content.startsWith('https://')) {
        final client = HttpClient();
        try {
          final req = await client.getUrl(Uri.parse(content));
          req.headers.set('User-Agent', 'OnlinePing/1.0');
          final res = await req.close().timeout(const Duration(seconds: 20));
          if (res.statusCode < 200 || res.statusCode >= 300) {
            return 'خطای سرور: HTTP ${res.statusCode}';
          }
          content = await res.transform(utf8.decoder).join();
        } finally {
          client.close();
        }
      }

      final parsed = parseLinks(content);
      if (parsed.isEmpty) return 'هیچ سروری در این محتوا پیدا نشد.';

      var added = 0;
      for (final s in parsed) {
        if (servers.any((x) => x.id == s.id)) continue;
        servers.add(s);
        added++;
      }
      if (added == 0) return 'این سرورها قبلاً اضافه شده بودند.';

      selectedId ??= servers.first.id;
      notifyListeners();
      await _save();
      pingAll();
      return null;
    } catch (e) {
      return 'خطا: $e';
    } finally {
      busy = false;
      notifyListeners();
    }
  }
}

// ─────────────────────────── پارس کانفیگ ───────────────────────────

String? _tryBase64(String input) {
  try {
    var n = input.replaceAll(RegExp(r'\s'), '').replaceAll('-', '+').replaceAll('_', '/');
    n = n + ('=' * ((4 - n.length % 4) % 4));
    return utf8.decode(base64.decode(n), allowMalformed: true);
  } catch (_) {
    return null;
  }
}

String _idOf(String raw) => 's${raw.hashCode.toRadixString(16)}';

List<Server> parseLinks(String raw) {
  final text = raw.contains('://') ? raw : (_tryBase64(raw) ?? raw);
  final out = <Server>[];
  for (final line in const LineSplitter().convert(text)) {
    final t = line.trim();
    if (t.isEmpty || !t.contains('://')) continue;
    final s = _parseOne(t);
    if (s != null) out.add(s);
  }
  return out;
}

Server? _parseOne(String link) {
  try {
    if (link.startsWith('vmess://')) return _vmess(link);
    if (link.startsWith('ss://')) return _ss(link);
    if (link.startsWith('vless://')) return _uri(link, 'VLESS');
    if (link.startsWith('trojan://')) return _uri(link, 'Trojan');
    return null;
  } catch (_) {
    return null;
  }
}

Server? _uri(String link, String protocol) {
  final u = Uri.parse(link);
  if (u.host.isEmpty) return null;
  final port = u.hasPort && u.port > 0 ? u.port : 443;
  return Server(
    id: _idOf(link),
    name: u.fragment.isNotEmpty ? u.fragment : u.host,
    host: u.host,
    port: port,
    protocol: protocol,
    raw: link,
  );
}

Server? _vmess(String link) {
  final decoded = _tryBase64(link.substring(8));
  if (decoded == null) return null;
  final map = jsonDecode(decoded);
  if (map is! Map) return null;
  final host = (map['add'] ?? '').toString();
  if (host.isEmpty) return null;
  final port = int.tryParse('${map['port'] ?? ''}') ?? 443;
  final ps = (map['ps'] ?? '').toString();
  return Server(
    id: _idOf(link),
    name: ps.isNotEmpty ? ps : host,
    host: host,
    port: port,
    protocol: 'VMess',
    raw: link,
  );
}

Server? _ss(String link) {
  var body = link.substring(5);
  String name = '';
  final hash = body.indexOf('#');
  if (hash >= 0) {
    name = Uri.decodeComponent(body.substring(hash + 1));
    body = body.substring(0, hash);
  }
  final q = body.indexOf('?');
  if (q >= 0) body = body.substring(0, q);

  String hostPart;
  if (body.contains('@')) {
    hostPart = body.split('@').last;
  } else {
    final d = _tryBase64(body);
    if (d == null || !d.contains('@')) return null;
    hostPart = d.split('@').last;
  }
  final i = hostPart.lastIndexOf(':');
  if (i <= 0) return null;
  final host = hostPart.substring(0, i);
  final port = int.tryParse(hostPart.substring(i + 1)) ?? 0;
  if (port <= 0) return null;
  return Server(
    id: _idOf(link),
    name: name.isNotEmpty ? name : host,
    host: host,
    port: port,
    protocol: 'SS',
    raw: link,
  );
}

// ─────────────────────────── ویجت‌های مشترک ───────────────────────────

class BrandLogo extends StatelessWidget {
  const BrandLogo({super.key, this.size = 44});
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * .3),
        gradient: const LinearGradient(
          colors: [AppColors.primary, AppColors.accent],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Icon(
        Icons.wifi_tethering_rounded,
        color: const Color(0xFF04150F),
        size: size * .55,
      ),
    );
  }
}

class TopBar extends StatelessWidget {
  const TopBar({super.key, required this.title, this.subtitle, this.actions = const [], this.brand = false});
  final String title;
  final String? subtitle;
  final List<Widget> actions;
  final bool brand;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
      child: Row(
        children: [
          if (brand) ...[const BrandLogo(size: 40), const SizedBox(width: 12)],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
                ),
                if (subtitle != null)
                  Text(
                    subtitle!,
                    style: const TextStyle(fontSize: 11.5, color: AppColors.muted),
                  ),
              ],
            ),
          ),
          ...actions,
        ],
      ),
    );
  }
}

class CardBox extends StatelessWidget {
  const CardBox({super.key, required this.child, this.padding = const EdgeInsets.all(16)});
  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.border),
      ),
      child: child,
    );
  }
}

// ─────────────────────────── صفحه ریشه ───────────────────────────

class RootScreen extends StatelessWidget {
  const RootScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final ready = context.select<AppState, bool>((s) => s.ready);
    if (!ready) {
      return const Scaffold(
        backgroundColor: AppColors.background,
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              BrandLogo(size: 88),
              SizedBox(height: 18),
              Text('onlineping',
                  style: TextStyle(fontSize: 26, fontWeight: FontWeight.w900, letterSpacing: 1)),
              SizedBox(height: 26),
              SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(strokeWidth: 2.4, color: AppColors.primary),
              ),
            ],
          ),
        ),
      );
    }
    return const Shell();
  }
}

class Shell extends StatefulWidget {
  const Shell({super.key});
  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  int _index = 0;

  static const List<Widget> _pages = [HomeScreen(), ServersScreen(), SettingsScreen()];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: IndexedStack(index: _index, children: _pages),
      bottomNavigationBar: Container(
        decoration: const BoxDecoration(
          color: AppColors.surface,
          border: Border(top: BorderSide(color: AppColors.border)),
        ),
        child: SafeArea(
          top: false,
          child: Row(
            children: [
              _tab(0, Icons.bolt_rounded, 'اتصال'),
              _tab(1, Icons.public_rounded, 'سرورها'),
              _tab(2, Icons.tune_rounded, 'تنظیمات'),
            ],
          ),
        ),
      ),
    );
  }

  Widget _tab(int i, IconData icon, String label) {
    final active = _index == i;
    final color = active ? AppColors.primary : AppColors.muted;
    return Expanded(
      child: InkWell(
        onTap: () => setState(() => _index = i),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 22, color: color),
              const SizedBox(height: 4),
              Text(
                label,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                  color: color,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────── تب اتصال ───────────────────────────

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  String _uptime(AppState s) {
    if (s.connectedAt == null) return '—';
    final d = DateTime.now().difference(s.connectedAt!);
    final h = d.inHours.toString().padLeft(2, '0');
    final m = (d.inMinutes % 60).toString().padLeft(2, '0');
    final sec = (d.inSeconds % 60).toString().padLeft(2, '0');
    return '$h:$m:$sec';
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final server = state.selected;
    final on = state.status == ConnectStatus.on;

    return SafeArea(
      child: Column(
        children: [
          TopBar(
            title: 'onlineping',
            brand: true,
            subtitle: on ? 'متصل' : 'قطع',
            actions: [
              IconButton(
                onPressed: state.servers.isEmpty ? null : state.pingAll,
                icon: const Icon(Icons.network_ping, color: AppColors.muted),
              ),
            ],
          ),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
              child: Column(
                children: [
                  CardBox(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                    child: Row(
                      children: [
                        Container(
                          width: 9,
                          height: 9,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: on ? AppColors.primary : AppColors.muted,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            on ? 'حالت نمایشی — تونل واقعی در نسخه بعد' : 'اتصال برقرار نیست',
                            style: const TextStyle(fontSize: 12, color: AppColors.muted),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 22),
                  GestureDetector(
                    onTap: server == null ? null : state.toggleConnect,
                    child: Container(
                      width: 190,
                      height: 190,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: RadialGradient(
                          colors: on
                              ? [AppColors.primary, AppColors.primary.withOpacity(.3)]
                              : [AppColors.surface, AppColors.background],
                        ),
                        border: Border.all(
                          color: AppColors.primary.withOpacity(on ? .9 : .25),
                          width: 2,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: AppColors.primary.withOpacity(on ? .45 : .10),
                            blurRadius: 44,
                            spreadRadius: 4,
                          ),
                        ],
                      ),
                      child: Center(
                        child: state.status == ConnectStatus.connecting
                            ? const CircularProgressIndicator(color: AppColors.primary)
                            : Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.power_settings_new_rounded,
                                    size: 54,
                                    color: on ? const Color(0xFF03211A) : AppColors.primary,
                                  ),
                                  const SizedBox(height: 10),
                                  Text(
                                    on ? 'قطع اتصال' : 'اتصال',
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w800,
                                      color: on ? const Color(0xFF03211A) : AppColors.muted,
                                    ),
                                  ),
                                ],
                              ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 22),
                  Row(
                    children: [
                      Expanded(
                        child: _stat(
                          Icons.speed_rounded,
                          'پینگ',
                          server?.pingMs == null || server!.pingMs! < 0
                              ? '—'
                              : '${server.pingMs} ms',
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(child: _stat(Icons.timer_outlined, 'زمان اتصال', _uptime(state))),
                      const SizedBox(width: 10),
                      Expanded(_stat(Icons.dns_rounded, 'سرورها', '${state.servers.length}')),
                    ],
                  ),
                  const SizedBox(height: 16),
                  InkWell(
                    onTap: state.servers.isEmpty
                        ? null
                        : () => _pickServer(context, state, server),
                    borderRadius: BorderRadius.circular(18),
                    child: CardBox(
                      padding: const EdgeInsets.all(14),
                      child: Row(
                        children: [
                          Container(
                            width: 44,
                            height: 44,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: AppColors.background,
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Text(
                              server?.flag.isNotEmpty == true ? server!.flag : '🌐',
                              style: const TextStyle(fontSize: 22),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  server?.name ?? 'سروری انتخاب نشده',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontWeight: FontWeight.w700),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  server == null
                                      ? 'از تب «سرورها» یک اشتراک اضافه کن'
                                      : '${server.host}:${server.port}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 11.5, color: AppColors.muted),
                                ),
                              ],
                            ),
                          ),
                          const Icon(Icons.unfold_more_rounded, color: AppColors.muted),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _stat(IconData icon, String label, String value) {
    return CardBox(
      padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 6),
      child: Column(
        children: [
          Icon(icon, size: 18, color: AppColors.primary),
          const SizedBox(height: 8),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 2),
          Text(label, style: const TextStyle(fontSize: 10.5, color: AppColors.muted)),
        ],
      ),
    );
  }

  void _pickServer(BuildContext context, AppState state, Server? current) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        top: false,
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.all(16),
          children: [
            const Center(
              child: Padding(
                padding: EdgeInsets.only(bottom: 10),
                child: Text('انتخاب سرور',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
              ),
            ),
            for (final s in state.servers)
              ListTile(
                onTap: () {
                  state.select(s.id);
                  Navigator.of(ctx).pop();
                },
                leading: Text(s.flag.isNotEmpty ? s.flag : '🌐',
                    style: const TextStyle(fontSize: 22)),
                title: Text(
                  s.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: s.id == current?.id ? AppColors.primary : AppColors.text,
                  ),
                ),
                subtitle: Text('${s.host}:${s.port}',
                    style: const TextStyle(fontSize: 11, color: AppColors.muted)),
                trailing: _pingBadge(s, state.pinging.contains(s.id)),
              ),
          ],
        ),
      ),
    );
  }
}

Widget _pingBadge(Server s, bool loading) {
  if (loading) {
    return const SizedBox(
      width: 16,
      height: 16,
      child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.primary),
    );
  }
  Color c;
  String t;
  if (s.pingMs == null) {
    c = AppColors.muted;
    t = '—';
  } else if (s.pingMs! < 0) {
    c = AppColors.danger;
    t = 'بدون پاسخ';
  } else {
    t = '${s.pingMs}ms';
    c = s.pingMs! < 120
        ? AppColors.ok
        : s.pingMs! < 300
            ? AppColors.warn
            : AppColors.danger;
  }
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
    decoration: BoxDecoration(color: c.withOpacity(.14), borderRadius: BorderRadius.circular(20)),
    child: Text(t, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: c)),
  );
}

// ─────────────────────────── تب سرورها ───────────────────────────

class ServersScreen extends StatelessWidget {
  const ServersScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final list = state.servers;

    return SafeArea(
      child: Column(
        children: [
          TopBar(
            title: 'سرورها',
            subtitle: '${list.length} سرور',
            actions: [
              IconButton(
                onPressed: list.isEmpty ? null : state.pingAll,
                icon: const Icon(Icons.network_ping, color: AppColors.muted),
              ),
              IconButton(
                onPressed: () => _openImport(context),
                icon: const Icon(Icons.add_circle_outline, color: AppColors.primary),
              ),
            ],
          ),
          Expanded(
            child: list.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 40),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.travel_explore_rounded,
                              size: 48, color: AppColors.primary),
                          const SizedBox(height: 16),
                          const Text('هنوز سروری نداری',
                              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                          const SizedBox(height: 6),
                          const Text(
                            'یک لینک اشتراک یا کانفیگ اضافه کن.',
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 12.5, color: AppColors.muted),
                          ),
                          const SizedBox(height: 18),
                          FilledButton.icon(
                            onPressed: () => _openImport(context),
                            style: FilledButton.styleFrom(
                              backgroundColor: AppColors.primary,
                              foregroundColor: const Color(0xFF03211A),
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14)),
                            ),
                            icon: const Icon(Icons.add_rounded),
                            label: const Text('افزودن اشتراک'),
                          ),
                        ],
                      ),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                    itemCount: list.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 10),
                    itemBuilder: (context, i) {
                      final s = list[i];
                      final sel = s.id == state.selected?.id;
                      return InkWell(
                        borderRadius: BorderRadius.circular(18),
                        onTap: () => state.select(s.id),
                        child: Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: sel
                                ? AppColors.primary.withOpacity(.10)
                                : AppColors.surface,
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(
                              color: sel
                                  ? AppColors.primary.withOpacity(.6)
                                  : AppColors.border,
                            ),
                          ),
                          child: Row(
                            children: [
                              Text(
                                s.flag.isNotEmpty ? s.flag : '🌐',
                                style: const TextStyle(fontSize: 22),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      s.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontWeight: FontWeight.w700,
                                        color: sel ? AppColors.primary : AppColors.text,
                                      ),
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      '${s.host}:${s.port} · ${s.protocol}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                          fontSize: 11, color: AppColors.muted),
                                    ),
                                  ],
                                ),
                              ),
                              _pingBadge(s, state.pinging.contains(s.id)),
                              IconButton(
                                onPressed: () => state.pingOne(s),
                                visualDensity: VisualDensity.compact,
                                icon: const Icon(Icons.refresh_rounded,
                                    size: 18, color: AppColors.muted),
                              ),
                              IconButton(
                                onPressed: () => state.remove(s),
                                visualDensity: VisualDensity.compact,
                                icon: const Icon(Icons.delete_outline,
                                    size: 18, color: AppColors.danger),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  void _openImport(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const ImportScreen()),
    );
  }
}

// ─────────────────────────── صفحه افزودن ───────────────────────────

class ImportScreen extends StatefulWidget {
  const ImportScreen({super.key});
  @override
  State<ImportScreen> createState() => _ImportScreenState();
}

class _ImportScreenState extends State<ImportScreen> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _snack(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: AppColors.border,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (data?.text != null) _controller.text = data!.text!.trim();
  }

  Future<void> _submit() async {
    final state = context.read<AppState>();
    final error = await state.import(_controller.text);
    if (!mounted) return;
    if (error == null) {
      Navigator.of(context).pop();
      _snack('اشتراک اضافه شد.');
    } else {
      _snack(error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final busy = context.watch<AppState>().busy;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        title: const Text('افزودن اشتراک', style: TextStyle(fontSize: 16)),
        leading: IconButton(
          onPressed: () => Navigator.of(context).pop(),
          icon: const Icon(Icons.close_rounded, color: AppColors.muted),
        ),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('لینک اشتراک، کانفیگ یا متن Base64 را وارد کن:',
                  style: TextStyle(fontSize: 12.5, color: AppColors.muted)),
              const SizedBox(height: 10),
              TextField(
                controller: _controller,
                maxLines: 6,
                minLines: 4,
                style: const TextStyle(fontSize: 12.5),
                decoration: InputDecoration(
                  hintText: 'https://...  یا  vless://...  یا  vmess://...',
                  hintStyle: const TextStyle(fontSize: 11.5, color: AppColors.muted),
                  filled: true,
                  fillColor: AppColors.surface,
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: const BorderSide(color: AppColors.border),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: const BorderSide(color: AppColors.primary),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _paste,
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.text,
                  side: const BorderSide(color: AppColors.border),
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
                icon: const Icon(Icons.content_paste_rounded, size: 18),
                label: const Text('جای‌گذاری از کلیپ‌بورد'),
              ),
              const SizedBox(height: 18),
              FilledButton(
                onPressed: busy ? null : _submit,
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  foregroundColor: const Color(0xFF03211A),
                  padding: const EdgeInsets.symmetric(vertical: 15),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
                child: busy
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                            strokeWidth: 2.4, color: Color(0xFF03211A)),
                      )
                    : const Text('افزودن',
                        style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
              ),
              const SizedBox(height: 14),
              const Text(
                'پشتیبانی: لینک اشتراک، VMess، VLESS، Trojan، Shadowsocks',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 11, color: AppColors.muted),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────── تب تنظیمات ───────────────────────────

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();

    return SafeArea(
      child: Column(
        children: [
          const TopBar(title: 'تنظیمات', subtitle: 'onlineping'),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
              children: [
                CardBox(
                  padding: EdgeInsets.zero,
                  child: Column(
                    children: [
                      ListTile(
                        leading: const Icon(Icons.network_ping, size: 20, color: AppColors.primary),
                        title: const Text('تست مجدد همه سرورها',
                            style: TextStyle(fontSize: 13.5)),
                        onTap: state.servers.isEmpty ? null : state.pingAll,
                      ),
                      const Divider(color: AppColors.border, height: 1),
                      ListTile(
                        leading:
                            const Icon(Icons.cleaning_services_rounded, size: 20, color: AppColors.danger),
                        title: const Text('پاک کردن همه داده‌ها',
                            style: TextStyle(fontSize: 13.5, color: AppColors.danger)),
                        onTap: () async {
                          final ok = await showDialog<bool>(
                            context: context,
                            builder: (ctx) => AlertDialog(
                              backgroundColor: AppColors.surface,
                              title: const Text('مطمئنی؟'),
                              content: const Text('همه سرورها حذف می‌شوند.'),
                              actions: [
                                TextButton(
                                  onPressed: () => Navigator.of(ctx).pop(false),
                                  child: const Text('انصراف',
                                      style: TextStyle(color: AppColors.muted)),
                                ),
                                TextButton(
                                  onPressed: () => Navigator.of(ctx).pop(true),
                                  child: const Text('حذف',
                                      style: TextStyle(color: AppColors.danger)),
                                ),
                              ],
                            ),
                          );
                          if (ok == true) state.clearAll();
                        },
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),
                const CardBox(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          BrandLogo(size: 34),
                          SizedBox(width: 10),
                          Text('onlineping',
                              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900)),
                        ],
                      ),
                      SizedBox(height: 12),
                      Text(
                        'نسخه ۱٫۰٫۰ — نسخه نمایشی.\n'
                        'در این نسخه مدیریت سرور، اشتراک و تست پینگ فعال است. '
                        'تونل واقعی VPN در نسخه بعدی اضافه می‌شود.',
                        style: TextStyle(fontSize: 12, color: AppColors.muted, height: 1.8),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
