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
  int _tabIndex = 0;
  String _searchQuery = '';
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
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _createSpace() async {
    try {
      await _channel.invokeMethod('createSpace');
      await _refreshAll();
    } on PlatformException catch (e) {
      _showSnack(e.message ?? 'Не удалось создать рабочее пространство');
    }
  }

  Future<void> _openSpaceApp() async {
    final ok = await _channel.invokeMethod<bool>('openSpaceApp') ?? false;
    if (!ok) {
      _showSnack('Откройте иконку «Duskify Space» с портфельчиком в меню приложений');
    }
  }

  Future<void> _installInSpace(AppItem app) async {
    final ok = await _channel.invokeMethod<bool>('installInSpace', {'packageName': app.packageName}) ?? false;
    if (ok) {
      _showSnack('${app.name} добавлен в Duskify Space');
      await _refreshAll();
    } else {
      _showSnack('Не удалось добавить ${app.name}');
    }
  }

  Future<void> _launchApp(AppItem app) async {
    if (app.isHidden) {
      await _channel.invokeMethod('setAppHidden', {'packageName': app.packageName, 'hidden': false});
      await _refreshAll();
    }
    final ok = await _channel.invokeMethod<bool>('launchApp', {'packageName': app.packageName}) ?? false;
    if (!ok) {
      _showSnack('Не удалось запустить ${app.name}');
    }
  }

  Future<void> _toggleFreeze(AppItem app) async {
    final nextHidden = !app.isHidden;
    final ok = await _channel.invokeMethod<bool>('setAppHidden', {
          'packageName': app.packageName,
          'hidden': nextHidden,
        }) ??
        false;
    if (ok) {
      _showSnack(nextHidden ? '${app.name} заморожен' : '${app.name} разморожен');
      await _refreshAll();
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
                Container(
                  padding: const EdgeInsets.all(22),
                  decoration: BoxDecoration(
                    color: const Color(0xFF7B61FF).withOpacity(0.15),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.shield_outlined, size: 64, color: Color(0xFF7B61FF)),
                ),
                const SizedBox(height: 24),
                const Text('Duskify Space', style: TextStyle(fontSize: 28, fontWeight: FontWeight.bold)),
                const SizedBox(height: 12),
                const Text(
                  'Изолированное пространство для банков и госсервисов. Приложения внутри работают напрямую без VPN, даже когда основной Duskify включён.',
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
                const Icon(Icons.verified_user, size: 72, color: Color(0xFF00E676)),
                const SizedBox(height: 20),
                const Text('Пространство готово', style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold)),
                const SizedBox(height: 12),
                const Text(
                  'Изолированный профиль активен. Нажмите кнопку ниже, чтобы перейти внутрь Duskify Space и добавить банковские приложения.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 15, color: Colors.white70, height: 1.4),
                ),
                const SizedBox(height: 32),
                SizedBox(
                  width: double.infinity,
                  height: 54,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF7B61FF),
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                    ),
                    onPressed: _openSpaceApp,
                    icon: const Icon(Icons.open_in_new),
                    label: const Text('Открыть Duskify Space', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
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
            const Icon(Icons.shield, color: Color(0xFF00E676), size: 22),
            const SizedBox(width: 8),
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
          ],
        ),
      ),
      body: _tabIndex == 0 ? _buildSpaceTab(spaceApps) : _buildCatalogTab(filteredAllApps),
      bottomNavigationBar: NavigationBar(
        backgroundColor: const Color(0xFF181624),
        indicatorColor: const Color(0xFF7B61FF).withOpacity(0.25),
        selectedIndex: _tabIndex,
        onDestinationSelected: (idx) => setState(() => _tabIndex = idx),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.apps_outlined),
            selectedIcon: Icon(Icons.apps, color: Color(0xFF7B61FF)),
            label: 'Мои приложения',
          ),
          NavigationDestination(
            icon: Icon(Icons.add_circle_outline),
            selectedIcon: Icon(Icons.add_circle, color: Color(0xFF7B61FF)),
            label: 'Добавить из системы',
          ),
        ],
      ),
    );
  }
  Widget _buildSpaceTab(List<AppItem> spaceApps) {
    if (spaceApps.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.account_balance_outlined, size: 56, color: Colors.white38),
              const SizedBox(height: 16),
              const Text('В пространстве пока пусто', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              const Text(
                'Перейдите на вкладку «Добавить из системы», чтобы перенести Сбер, Т-Банк или другие приложения.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white60),
              ),
              const SizedBox(height: 20),
              ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF7B61FF)),
                onPressed: () => setState(() => _tabIndex = 1),
                child: const Text('Выбрать приложения', style: TextStyle(color: Colors.white)),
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
            contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            leading: _buildAppIcon(app),
            title: Text(
              app.name,
              style: TextStyle(fontWeight: FontWeight.w600, color: app.isHidden ? Colors.white54 : Colors.white),
            ),
            subtitle: Text(
              app.isHidden ? 'Заморожено (не работает в фоне)' : 'Готово к запуску без VPN',
              style: TextStyle(fontSize: 12, color: app.isHidden ? Colors.amber : const Color(0xFF00E676)),
            ),
            trailing: IconButton(
              tooltip: app.isHidden ? 'Разморозить' : 'Заморозить',
              icon: Icon(
                app.isHidden ? Icons.ac_unit : Icons.pause_circle_outline,
                color: app.isHidden ? Colors.lightBlueAccent : Colors.white54,
              ),
              onPressed: () => _toggleFreeze(app),
            ),
            onTap: () => _launchApp(app),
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
              hintText: 'Поиск банка или приложения...',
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
                  onPressed: () => _installInSpace(app),
                  child: const Text('Добавить'),
                );
              }
              return Card(
                color: const Color(0xFF181624),
                margin: const EdgeInsets.only(bottom: 8),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                child: ListTile(
                  leading: _buildAppIcon(app),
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

  Widget _buildAppIcon(AppItem app) {
    if (app.iconBytes != null) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Image.memory(app.iconBytes!, width: 44, height: 44, fit: BoxFit.cover),
      );
    }
    return Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(color: Colors.white10, borderRadius: BorderRadius.circular(12)),
      child: const Icon(Icons.android, color: Colors.white54),
    );
  }
}
