import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
  ));
  runApp(const DuskifySpaceApp());
}

class DuskifySpaceApp extends StatelessWidget {
  const DuskifySpaceApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Duskify Space',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF0E0D15),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFF7B61FF),
          secondary: Color(0xFF00E676),
          surface: Color(0xFF181624),
        ),
      ),
      home: const SpaceHomeScreen(),
    );
  }
}

class AppItem {
  final String name;
  final String packageName;
  final bool installedInSpace;
  final bool isHidden;
  final Uint8List? iconBytes;

  AppItem({
    required this.name,
    required this.packageName,
    required this.installedInSpace,
    required this.isHidden,
    this.iconBytes,
  });

  factory AppItem.fromMap(Map<dynamic, dynamic> map) {
    Uint8List? bytes;
    final b64 = map['icon']?.toString() ?? '';
    if (b64.isNotEmpty) {
      try {
        bytes = base64Decode(b64);
      } catch (_) {}
    }
    return AppItem(
      name: map['name']?.toString() ?? '',
      packageName: map['packageName']?.toString() ?? '',
      installedInSpace: map['installedInSpace'] == true,
      isHidden: map['isHidden'] == true,
      iconBytes: bytes,
    );
  }
}

class SpaceHomeScreen extends StatefulWidget {
  const SpaceHomeScreen({super.key});

  @override
  State<SpaceHomeScreen> createState() => _SpaceHomeScreenState();
}

class _SpaceHomeScreenState extends State<SpaceHomeScreen> with WidgetsBindingObserver {
  static const _channel = MethodChannel('online.skydpi.duskifyspace/space');

  bool _loading = true;
  bool _isInsideSpace = false;
  bool _hasWorkProfile = false;
  bool _autoRedirected = false;
  int _tabIndex = 0;
  String _searchQuery = '';
  String? _pendingMovePkg;
  String? _pendingMoveName;
  String? _movingAppName;
  List<AppItem> _apps = [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refreshAll();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshAll();
    }
  }
  Future<void> _refreshAll() async {
    try {
      final status = await _channel.invokeMapMethod<String, dynamic>('getStatus');
      final inside = status?['isInsideSpace'] == true;
      final hasProfile = status?['hasWorkProfile'] == true;

      if (!inside && hasProfile) {
        await _openSpaceApp();
        return;
      }


      List<AppItem> loadedApps = [];
      if (inside) {
        final rawList = await _channel.invokeListMethod<dynamic>('getApps', {'onlySpace': false});
        if (rawList != null) {
          loadedApps = rawList.map((e) => AppItem.fromMap(e as Map)).toList();
        }
      }

      if (mounted) {
        setState(() {
          _isInsideSpace = inside;
          _hasWorkProfile = hasProfile;
          _apps = loadedApps;
          _loading = false;
        });

        if (_pendingMovePkg != null && loadedApps.any((a) => a.packageName == _pendingMovePkg && a.installedInSpace)) {
          final pkg = _pendingMovePkg!;
          final name = _pendingMoveName ?? 'Приложение';
          _pendingMovePkg = null;
          _pendingMoveName = null;
          _movingAppName = null;
          _tabIndex = 0;
          _askRemoveOriginal(pkg, name);
        }
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _askRemoveOriginal(String pkg, String name) async {
    final remove = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF181624),
        title: Text('$name перенесено'),
        content: Text('Удалить оригинал «$name» с основного рабочего стола, чтобы остался только изолированный вариант в папке Work?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Оставить оба')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF7B61FF), foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Удалить оригинал'),
          ),
        ],
      ),
    );
    if (remove == true) {
      await _channel.invokeMethod('uninstallOriginal', {'packageName': pkg});
    }
  }

  Future<void> _createSpace() async {
    try {
      await _channel.invokeMethod('createSpace');
      await _refreshAll();
    } on PlatformException catch (e) {
      _showSnack(e.message ?? 'Не удалось создать пространство');
    }
  }

  Future<void> _openSpaceApp() async {
    final ok = await _channel.invokeMethod<bool>('openSpaceApp') ?? false;
    if (!ok) {
      _showSnack('Откройте ярлык «Duskify Space» в папке Work');
    }
  }

  Future _moveToSpace(AppItem app) async {
    setState(() {
      _pendingMovePkg = app.packageName;
      _pendingMoveName = app.name;
      _movingAppName = app.name;
    });
    final ok = await _channel.invokeMethod('installInSpace', {'packageName': app.packageName}) ?? false;
    if (!ok) {
      if (mounted) {
        setState(() {
          _pendingMovePkg = null;
          _pendingMoveName = null;
          _movingAppName = null;
        });
      }
      _showSnack('Не удалось запустить установку ${app.name}');
      return;
    }
    for (int i = 0; i < 20; i++) {
      await Future.delayed(const Duration(milliseconds: 800));
      if (!mounted || _pendingMovePkg == null) break;
      await _refreshAll();
    }
    if (mounted && _movingAppName != null) {
      setState(() => _movingAppName = null);
    }
  }

  Future<void> _removeFromSpace(AppItem app) async {
    await _channel.invokeMethod('uninstallFromSpace', {'packageName': app.packageName});
  }

  Future<void> _toggleFreeze(AppItem app) async {
    final nextHidden = !app.isHidden;
    final ok = await _channel.invokeMethod<bool>('setAppHidden', {
          'packageName': app.packageName,
          'hidden': nextHidden,
        }) ??
        false;
    if (ok) {
      _showSnack(nextHidden ? '${app.name} скрыто из папки Work' : '${app.name} снова видно в папке Work');
      await _refreshAll();
    }
  }

    Future _confirmWipeSpace() async {
    final ok = await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF181624),
        title: const Text('Удалить пространство?'),
        content: const Text(
          'Папка Work и все копии приложений внутри неё будут удалены. После этого вы сможете удалить само приложение Duskify Space.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Отмена')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Удалить'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await _channel.invokeMethod('wipeSpace');
    }
  }

  void _showSnack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg, style: const TextStyle(color: Colors.white)),
        backgroundColor: const Color(0xFF252236),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Widget _buildBrandLogo({double size = 28, double radius = 8}) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: Image.asset('assets/icon.png', width: size, height: size, fit: BoxFit.cover),
    );
  }
  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator(color: Color(0xFF7B61FF))),
      );
    }

    if (!_hasWorkProfile) {
      return Scaffold(
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _buildBrandLogo(size: 88, radius: 22),
                const SizedBox(height: 24),
                const Text('Duskify Space', style: TextStyle(fontSize: 28, fontWeight: FontWeight.bold)),
                const SizedBox(height: 12),
                const Text(
                  'Изолированное пространство для приложений, которые нужно отделить от основной системы и VPN.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 15, color: Colors.white70, height: 1.4),
                ),
                const SizedBox(height: 32),
                SizedBox(
                  width: double.infinity,
                  height: 54,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF7B61FF),
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                    ),
                    onPressed: _createSpace,
                    child: const Text('Создать пространство', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    if (!_isInsideSpace) {
      return Scaffold(
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _buildBrandLogo(size: 88, radius: 22),
                const SizedBox(height: 20),
                const Text('Пространство готово', style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold)),
                const SizedBox(height: 12),
                const Text(
                  'Ваша папка Work активна. Откройте управление, чтобы перенести нужные приложения или скрыть их иконки.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 15, color: Colors.white70, height: 1.4),
                ),
                const SizedBox(height: 32),
                SizedBox(
                  width: double.infinity,
                  height: 54,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF7B61FF),
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                    ),
                    onPressed: _openSpaceApp,
                    child: const Text('Открыть управление', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final spaceApps = _apps.where((a) => a.installedInSpace).toList();
    final filteredAllApps = _apps.where((a) {
      if (_searchQuery.isEmpty) return true;
      return a.name.toLowerCase().contains(_searchQuery.toLowerCase()) ||
          a.packageName.toLowerCase().contains(_searchQuery.toLowerCase());
    }).toList();

    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFF0E0D15),
        elevation: 0,
        title: Row(
          children: [
            _buildBrandLogo(size: 28, radius: 8),
            const SizedBox(width: 10),
            const Text('Duskify Space', style: TextStyle(fontWeight: FontWeight.bold)),
            const Spacer(),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: const Color(0xFF00E676).withOpacity(0.15),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Text('Без VPN', style: TextStyle(color: Color(0xFF00E676), fontSize: 12, fontWeight: FontWeight.w600)),
              ),
                       const SizedBox(width: 10),
            const Text('Duskify Space', style: TextStyle(fontWeight: FontWeight.bold)),
            const Spacer(),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: const Color(0xFF00E676).withOpacity(0.15),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Text('Без VPN', style: TextStyle(color: Color(0xFF00E676), fontSize: 12, fontWeight: FontWeight.w600)),
            ),
            const SizedBox(width: 8),
            InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: _confirmWipeSpace,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: Colors.redAccent.withOpacity(0.15),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Text('Удалить всё', style: TextStyle(color: Colors.redAccent, fontSize: 12, fontWeight: FontWeight.w600)),
              ),
            ),
          ],
        ),
      ),
      body: Stack(
        children: [
          _tabIndex == 0 ? _buildManageList(spaceApps) : _buildCatalogTab(filteredAllApps),
          if (_movingAppName != null)
            Container(
              color: Colors.black87,
              child: Center(
                child: Container(
                  margin: const EdgeInsets.symmetric(horizontal: 32),
                  padding: const EdgeInsets.all(24),
                  decoration: BoxDecoration(
                    color: const Color(0xFF181624),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: Colors.white12),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const CircularProgressIndicator(color: Color(0xFF7B61FF)),
                      const SizedBox(height: 20),
                      Text(
                        'Переносим $_movingAppName...',
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'Подтвердите установку и подождите пару секунд, пока система создаёт изолированную копию.',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 13, color: Colors.white60),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        backgroundColor: const Color(0xFF181624),
        indicatorColor: const Color(0xFF7B61FF).withOpacity(0.25),
        selectedIndex: _tabIndex,
        onDestinationSelected: (idx) => setState(() => _tabIndex = idx),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.shield_outlined),
            selectedIcon: Icon(Icons.shield, color: Color(0xFF7B61FF)),
            label: 'В папке Work',
          ),
          NavigationDestination(
            icon: Icon(Icons.drive_file_move_outline),
            selectedIcon: Icon(Icons.drive_file_move, color: Color(0xFF7B61FF)),
            label: 'Перенести',
          ),
        ],
      ),
    );
  }

  Widget _buildManageList(List<AppItem> spaceApps) {
    if (spaceApps.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _buildBrandLogo(size: 64, radius: 18),
              const SizedBox(height: 16),
              const Text('В папке Work пока пусто', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              const Text(
                'Перейдите на вкладку «Перенести», чтобы переместить нужные приложения в изолированную папку Work.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 14, color: Colors.white60),
              ),
              const SizedBox(height: 24),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF7B61FF),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
                onPressed: () => setState(() => _tabIndex = 1),
                child: const Text('Выбрать приложения'),
              ),
            ],
          ),
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: spaceApps.length,
      itemBuilder: (context, index) {
        final app = spaceApps[index];
        return Card(
          color: const Color(0xFF181624),
          margin: const EdgeInsets.only(bottom: 10),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          child: ListTile(
            leading: Opacity(opacity: app.isHidden ? 0.45 : 1.0, child: _buildAppIcon(app, size: 44)),
            title: Text(app.name, style: const TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Text(
              app.isHidden ? 'Скрыто (не видно в папке Work)' : 'Активно в папке Work',
              style: TextStyle(fontSize: 12, color: app.isHidden ? Colors.lightBlueAccent : const Color(0xFF00E676)),
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: app.isHidden ? 'Показать в папке' : 'Скрыть из папки',
                  icon: Icon(
                    app.isHidden ? Icons.visibility_off : Icons.visibility,
                    color: app.isHidden ? Colors.lightBlueAccent : Colors.white70,
                  ),
                  onPressed: () => _toggleFreeze(app),
                ),
                IconButton(
                  tooltip: 'Удалить из папки',
                  icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
                  onPressed: () => _removeFromSpace(app),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildCatalogTab(List<AppItem> apps) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: TextField(
            decoration: InputDecoration(
              hintText: 'Поиск приложения для переноса...',
              prefixIcon: const Icon(Icons.search),
              filled: true,
              fillColor: const Color(0xFF181624),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
            ),
            onChanged: (val) => setState(() => _searchQuery = val),
          ),
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            itemCount: apps.length,
            itemBuilder: (context, index) {
              final app = apps[index];
              Widget trailingWidget;
              if (app.installedInSpace) {
                trailingWidget = const Icon(Icons.check_circle, color: Color(0xFF00E676));
              } else {
                trailingWidget = ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF7B61FF),
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  onPressed: () => _moveToSpace(app),
                  child: const Text('Перенести'),
                );
              }
              return Card(
                color: const Color(0xFF181624),
                margin: const EdgeInsets.only(bottom: 8),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                child: ListTile(
                  leading: _buildAppIcon(app, size: 44),
                  title: Text(app.name, style: const TextStyle(fontWeight: FontWeight.w500)),
                  subtitle: Text(app.packageName, style: const TextStyle(fontSize: 11, color: Colors.white38)),
                  trailing: trailingWidget,
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildAppIcon(AppItem app, {double size = 44}) {
    if (app.iconBytes != null) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: Image.memory(app.iconBytes!, width: size, height: size, fit: BoxFit.cover),
      );
    }
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: Colors.white10, borderRadius: BorderRadius.circular(14)),
      child: const Icon(Icons.android, color: Colors.white54),
    );
  }
}
