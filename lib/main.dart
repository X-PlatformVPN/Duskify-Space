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

      if (!inside && hasProfile && !_autoRedirected) {
        _autoRedirected = true;
        await _openSpaceApp();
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
      _showSnack(e.message ?? 'Не удалось создать изолированную папку');
    }
  }

  Future<void> _openSpaceApp() async {
    final ok = await _channel.invokeMethod<bool>('openSpaceApp') ?? false;
    if (!ok) {
      _showSnack('Откройте ярлык «Duskify Space» с портфелем в меню приложений');
    }
  }

  Future<void> _installInSpace(AppItem app) async {
    final ok = await _channel.invokeMethod<bool>('installInSpace', {'packageName': app.packageName}) ?? false;
    if (ok) {
      _showSnack('Подтвердите установку ${app.name}');
      await _refreshAll();
    } else {
      _showSnack('Не удалось запустить установку ${app.name}');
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
      _showSnack(nextHidden ? '${app.name} заморожено' : '${app.name} активно');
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
                  'Защищённая папка для приложений, которые вы хотите изолировать. Они работают напрямую без VPN и отделены от основной системы.',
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
                    child: const Text('Создать папку', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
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
                const Text('Папка готова', style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold)),
                const SizedBox(height: 12),
                const Text(
                  'Изолированная папка активна. Нажмите кнопку ниже, чтобы открыть её и добавить нужные приложения.',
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
                    icon: const Icon(Icons.folder_open),
                    label: const Text('Открыть папку', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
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
          ],
        ),
      ),
      body: _tabIndex == 0 ? _buildFolderGrid(spaceApps) : _buildCatalogTab(filteredAllApps),
      bottomNavigationBar: NavigationBar(
        backgroundColor: const Color(0xFF181624),
        indicatorColor: const Color(0xFF7B61FF).withOpacity(0.25),
        selectedIndex: _tabIndex,
        onDestinationSelected: (idx) => setState(() => _tabIndex = idx),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.folder_outlined),
            selectedIcon: Icon(Icons.folder, color: Color(0xFF7B61FF)),
            label: 'Моя папка',
          ),
          NavigationDestination(
            icon: Icon(Icons.add_circle_outline),
            selectedIcon: Icon(Icons.add_circle, color: Color(0xFF7B61FF)),
            label: 'Добавить',
          ),
        ],
      ),
    );
  }
  Widget _buildFolderGrid(List<AppItem> spaceApps) {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: const Color(0xFF181624),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: Colors.white10),
            ),
            child: spaceApps.isEmpty
                ? Column(
                    children: [
                      const SizedBox(height: 12),
                      _buildBrandLogo(size: 56, radius: 16),
                      const SizedBox(height: 12),
                      const Text('Папка пока пуста', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 6),
                      const Text(
                        'Добавьте сюда приложения, которые хотите изолировать от основной системы и VPN.',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 13, color: Colors.white60),
                      ),
                      const SizedBox(height: 16),
                      ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF7B61FF),
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                        onPressed: () => setState(() => _tabIndex = 1),
                        icon: const Icon(Icons.add),
                        label: const Text('Добавить приложения'),
                      ),
                    ],
                  )
                : GridView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 3,
                      childAspectRatio: 0.85,
                      crossAxisSpacing: 12,
                      mainAxisSpacing: 12,
                    ),
                    itemCount: spaceApps.length + 1,
                    itemBuilder: (context, index) {
                      if (index == spaceApps.length) {
                        return InkWell(
                          borderRadius: BorderRadius.circular(16),
                          onTap: () => setState(() => _tabIndex = 1),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Container(
                                width: 54,
                                height: 54,
                                decoration: BoxDecoration(
                                  color: const Color(0xFF7B61FF).withOpacity(0.18),
                                  borderRadius: BorderRadius.circular(16),
                                ),
                                child: const Icon(Icons.add, color: Color(0xFF7B61FF), size: 28),
                              ),
                              const SizedBox(height: 8),
                              const Text('Добавить', style: TextStyle(fontSize: 12, color: Colors.white70)),
                            ],
                          ),
                        );
                      }

                      final app = spaceApps[index];
                      return InkWell(
                        borderRadius: BorderRadius.circular(16),
                        onTap: () => _launchApp(app),
                        onLongPress: () => _toggleFreeze(app),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Stack(
                              children: [
                                Opacity(opacity: app.isHidden ? 0.45 : 1.0, child: _buildAppIcon(app, size: 54)),
                                if (app.isHidden)
                                  const Positioned(
                                    right: 0,
                                    bottom: 0,
                                    child: CircleAvatar(
                                      radius: 10,
                                      backgroundColor: Color(0xFF0E0D15),
                                      child: Icon(Icons.ac_unit, size: 12, color: Colors.lightBlueAccent),
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Text(
                              app.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                                color: app.isHidden ? Colors.white54 : Colors.white,
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
          if (spaceApps.isNotEmpty) ...[
            const SizedBox(height: 12),
            const Text(
              'Нажмите на иконку, чтобы открыть • Удерживайте, чтобы заморозить',
              style: TextStyle(fontSize: 12, color: Colors.white38),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildCatalogTab(List<AppItem> apps) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: TextField(
            decoration: InputDecoration(
              hintText: 'Поиск приложения для изоляции...',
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
                  child: const Text('В папку'),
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
