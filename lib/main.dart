import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui';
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
        scaffoldBackgroundColor: const Color(0xFF0B0A12),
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

class SpaceFolder {
  final String id;
  String name;
  String category;
  int colorValue;

  SpaceFolder({
    required this.id,
    required this.name,
    required this.category,
    required this.colorValue,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'category': category,
        'colorValue': colorValue,
      };

  factory SpaceFolder.fromJson(Map<String, dynamic> map) => SpaceFolder(
        id: map['id']?.toString() ?? 'folder_${DateTime.now().millisecondsSinceEpoch}',
        name: map['name']?.toString() ?? 'Папка',
        category: map['category']?.toString() ?? '',
        colorValue: (map['colorValue'] as num?)?.toInt() ?? 0xFF7B61FF,
      );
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
  static const String _desktopKey = '__desktop__';

  bool _loading = true;
  bool _isInsideSpace = false;
  bool _hasWorkProfile = false;
  bool _showTransferSheet = false;
  String _searchQuery = '';
  String? _pendingMovePkg;
  String? _pendingMoveName;
  String? _pendingTargetFolderId;
  String? _movingAppName;
  String? _openedFolderId;

  List<AppItem> _apps = [];
  List<SpaceFolder> _folders = [];
  Map<String, String> _appFolderMap = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initData();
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

  Future<void> _initData() async {
    await _loadFoldersState();
    await _refreshAll();
  }

  Future<void> _loadFoldersState() async {
    try {
      final raw = await _channel.invokeMethod<String>('getFoldersData') ?? '';
      if (raw.isNotEmpty) {
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        final fList = (decoded['folders'] as List<dynamic>?)
                ?.map((e) => SpaceFolder.fromJson(e as Map<String, dynamic>))
                .where((f) => !(f.id == 'default' && f.name == 'Основное'))
                .toList() ??
            [];
        final mapRaw = (decoded['appMap'] as Map<String, dynamic>?) ?? {};
        _folders = fList;
        _appFolderMap = mapRaw.map((k, v) {
          final val = v.toString();
          return MapEntry(k, val == 'default' ? _desktopKey : val);
        });
      }
    } catch (_) {}
  }

  Future<void> _saveFoldersState() async {
    try {
      final payload = jsonEncode({
        'folders': _folders.map((f) => f.toJson()).toList(),
        'appMap': _appFolderMap,
      });
      await _channel.invokeMethod('saveFoldersData', {'json': payload});
    } catch (_) {}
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
          final targetFolder = _pendingTargetFolderId ?? _desktopKey;
          _pendingMovePkg = null;
          _pendingMoveName = null;
          _pendingTargetFolderId = null;
          _movingAppName = null;
          _appFolderMap[pkg] = targetFolder;
          await _saveFoldersState();
          setState(() {
            _showTransferSheet = false;
            _openedFolderId = targetFolder == _desktopKey ? null : targetFolder;
          });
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
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text('$name добавлено'),
        content: Text('Удалить оригинал «$name» с основного экрана телефона, чтобы остался только изолированный вариант?'),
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

  Future<void> _startMoveFlow(AppItem app) async {
    if (_folders.isEmpty) {
      _pendingTargetFolderId = _openedFolderId ?? _desktopKey;
      await _moveToSpace(app);
      return;
    }

    String selectedTarget = _openedFolderId ?? _desktopKey;
    final chosenId = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => AlertDialog(
          backgroundColor: const Color(0xFF181624),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: Text('Куда добавить ${app.name}?'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              RadioListTile<String>(
                value: _desktopKey,
                groupValue: selectedTarget,
                activeColor: const Color(0xFF7B61FF),
                title: const Text('На рабочий стол'),
                onChanged: (val) {
                  if (val != null) setModalState(() => selectedTarget = val);
                },
              ),
              ..._folders.map((folder) {
                return RadioListTile<String>(
                  value: folder.id,
                  groupValue: selectedTarget,
                  activeColor: Color(folder.colorValue),
                  title: Text(folder.name),
                  onChanged: (val) {
                    if (val != null) setModalState(() => selectedTarget = val);
                  },
                );
              }),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Отмена')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF7B61FF), foregroundColor: Colors.white),
              onPressed: () => Navigator.pop(ctx, selectedTarget),
              child: const Text('Добавить'),
            ),
          ],
        ),
      ),
    );

    if (chosenId == null) return;
    _pendingTargetFolderId = chosenId;
    await _moveToSpace(app);
  }

  Future<void> _moveToSpace(AppItem app) async {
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
      _showSnack(nextHidden ? '${app.name} заморожено и скрыто' : '${app.name} снова активно');
      await _refreshAll();
    }
  }

  Future<void> _toggleFolderVisibility(SpaceFolder folder, List<AppItem> folderApps, bool hideAll) async {
    for (final app in folderApps) {
      await _channel.invokeMethod('setAppHidden', {'packageName': app.packageName, 'hidden': hideAll});
    }
    _showSnack(hideAll ? 'Папка «${folder.name}» заморожена' : 'Папка «${folder.name}» разморожена');
    await _refreshAll();
  }

  Future<SpaceFolder?> _showCreateFolderDialog({AppItem? initialApp}) async {
    final nameCtrl = TextEditingController();
    int selectedColor = 0xFF7B61FF;
    final colors = [0xFF7B61FF, 0xFF00E676, 0xFF29B6F6, 0xFFFF7043, 0xFFEC407A, 0xFFFFCA28];

    final created = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => AlertDialog(
          backgroundColor: const Color(0xFF181624),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: const Text('Новая папка'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: nameCtrl,
                autofocus: true,
                decoration: InputDecoration(
                  hintText: 'Название папки',
                  filled: true,
                  fillColor: const Color(0xFF0E0D15),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                ),
              ),
              const SizedBox(height: 16),
              const Text('Цвет папки:', style: TextStyle(fontSize: 13, color: Colors.white70)),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: colors.map((c) {
                  return GestureDetector(
                    onTap: () => setModalState(() => selectedColor = c),
                    child: CircleAvatar(
                      radius: 16,
                      backgroundColor: Color(c),
                      child: selectedColor == c ? const Icon(Icons.check, size: 16, color: Colors.white) : null,
                    ),
                  );
                }).toList(),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Отмена')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: Color(selectedColor), foregroundColor: Colors.white),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Создать'),
            ),
          ],
        ),
      ),
    );

    if (created == true && nameCtrl.text.trim().isNotEmpty) {
      final newFolder = SpaceFolder(
        id: DateTime.now().millisecondsSinceEpoch.toString(),
        name: nameCtrl.text.trim(),
        category: '',
        colorValue: selectedColor,
      );
      setState(() {
        _folders.add(newFolder);
        if (initialApp != null) {
          _appFolderMap[initialApp.packageName] = newFolder.id;
        }
        _openedFolderId = newFolder.id;
      });
      await _saveFoldersState();
      return newFolder;
    }
    return null;
  }

  Future<void> _renameFolder(SpaceFolder folder) async {
    final ctrl = TextEditingController(text: folder.name);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF181624),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text('Переименовать папку'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: InputDecoration(
            filled: true,
            fillColor: const Color(0xFF0E0D15),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Отмена')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Color(folder.colorValue), foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Сохранить'),
          ),
        ],
      ),
    );
    if (ok == true && ctrl.text.trim().isNotEmpty) {
      setState(() => folder.name = ctrl.text.trim());
      await _saveFoldersState();
    }
  }

    Future<void> _deleteFolder(SpaceFolder folder, List<AppItem> folderApps) async {
    final del = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF181624),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text('Удалить папку «${folder.name}»?'),
        content: const Text('Приложения из этой папки вернутся на рабочий стол.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Отмена')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Удалить', style: TextStyle(color: Colors.redAccent)),
          ),
        ],
      ),
    );
    if (del == true) {
      setState(() {
        for (final a in folderApps) {
          _appFolderMap[a.packageName] = _desktopKey;
        }
        _folders.removeWhere((f) => f.id == folder.id);
        if (_openedFolderId == folder.id) _openedFolderId = null;
      });
      await _saveFoldersState();
    }
  }

    void _showAppContextMenu(AppItem app) {
    final currentLoc = _appFolderMap[app.packageName] ?? _desktopKey;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF181624),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.78),
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(width: 40, height: 4, decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(2))),
                const SizedBox(height: 12),
                ListTile(
                  leading: _buildAppIcon(app, size: 42),
                  title: Text(app.name, style: const TextStyle(fontWeight: FontWeight.bold)),
                  subtitle: Text(app.isHidden ? 'Заморожено (скрыто)' : 'Активно на рабочем столе',
                      style: const TextStyle(fontSize: 12, color: Colors.white54)),
                ),
                const Divider(color: Colors.white10),
                ListTile(
                  dense: true,
                  leading: Icon(app.isHidden ? Icons.visibility : Icons.visibility_off, color: Colors.lightBlueAccent),
                  title: Text(app.isHidden ? 'Показать и разморозить' : 'Заморозить и скрыть'),
                  onTap: () {
                    Navigator.pop(ctx);
                    _toggleFreeze(app);
                  },
                ),
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.delete_outline, color: Colors.redAccent),
                  title: const Text('Удалить из пространства', style: TextStyle(color: Colors.redAccent)),
                  onTap: () {
                    Navigator.pop(ctx);
                    _removeFromSpace(app);
                  },
                ),
                const Divider(color: Colors.white10),
                if (currentLoc != _desktopKey)
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.grid_view_rounded, color: Colors.white70),
                    title: const Text('Вынести на рабочий стол'),
                    onTap: () async {
                      Navigator.pop(ctx);
                      setState(() => _appFolderMap[app.packageName] = _desktopKey);
                      await _saveFoldersState();
                    },
                  ),
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.create_new_folder_outlined, color: Color(0xFF7B61FF)),
                  title: const Text('В новую папку...'),
                  onTap: () async {
                    Navigator.pop(ctx);
                    await _showCreateFolderDialog(initialApp: app);
                  },
                ),
                ..._folders.where((f) => f.id != currentLoc).map((f) => ListTile(
                      dense: true,
                      leading: Icon(Icons.folder, color: Color(f.colorValue)),
                      title: Text('В папку «${f.name}»'),
                      onTap: () async {
                        Navigator.pop(ctx);
                        setState(() {
                          _appFolderMap[app.packageName] = f.id;
                          _openedFolderId = f.id;
                        });
                        await _saveFoldersState();
                      },
                    )),
              ],
            ),
          ),
        ),
      ),
    );
  }
  Future<void> _confirmWipeSpace() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF181624),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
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
                  'Изолированный рабочий стол для ваших приложений с папками, заморозкой и отдельной сетью.',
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
                  'Ваше изолированное пространство активно. Нажмите ниже, чтобы открыть рабочий стол.',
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
                    child: const Text('Открыть рабочий стол', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final spaceApps = _apps.where((a) => a.installedInSpace).toList();
    for (final app in spaceApps) {
      final mapped = _appFolderMap[app.packageName];
      if (mapped == null || (mapped != _desktopKey && !_folders.any((f) => f.id == mapped))) {
        _appFolderMap[app.packageName] = _desktopKey;
      }
    }

    final desktopApps = spaceApps.where((a) => (_appFolderMap[a.packageName] ?? _desktopKey) == _desktopKey).toList();
    final filteredAllApps = _apps.where((a) {
      if (_searchQuery.isEmpty) return true;
      return a.name.toLowerCase().contains(_searchQuery.toLowerCase()) ||
          a.packageName.toLowerCase().contains(_searchQuery.toLowerCase());
    }).toList();

    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF141126), Color(0xFF0B0A12), Color(0xFF0E121D)],
          ),
        ),
        child: SafeArea(
          child: Stack(
            children: [
              Column(
                children: [
                  _buildTopStatusBar(),
                  Expanded(
                    child: _showTransferSheet
                        ? _buildCatalogView(filteredAllApps)
                        : _buildLauncherDesktop(spaceApps, desktopApps),
                  ),
                  if (!_showTransferSheet) _buildBottomDock(spaceApps),
                ],
              ),
              if (_openedFolderId != null && !_showTransferSheet) _buildFolderPopupOverlay(spaceApps),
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
        ),
      ),
    );
  }
  Widget _buildTopStatusBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
      child: Row(
        children: [
          _buildBrandLogo(size: 26, radius: 7),
          const SizedBox(width: 8),
          const Text('Duskify Space', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, letterSpacing: 0.2)),
          const Spacer(),
          if (!_showTransferSheet)
            InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () => _showCreateFolderDialog(),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: const Color(0xFF7B61FF).withOpacity(0.18),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFF7B61FF).withOpacity(0.35)),
                ),
                child: const Row(
                  children: [
                    Icon(Icons.create_new_folder_outlined, size: 15, color: Color(0xFFB39DFF)),
                    SizedBox(width: 5),
                    Text('+ Папка', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFFD6C9FF))),
                  ],
                ),
              ),
            ),
          const SizedBox(width: 8),
          InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: _confirmWipeSpace,
            child: Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: Colors.redAccent.withOpacity(0.14),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Icon(Icons.delete_forever_outlined, size: 18, color: Colors.redAccent),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLauncherDesktop(List<AppItem> allSpaceApps, List<AppItem> desktopApps) {
    if (allSpaceApps.isEmpty && _folders.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: const Color(0xFF7B61FF).withOpacity(0.12),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.apps_rounded, size: 48, color: Color(0xFF7B61FF)),
              ),
              const SizedBox(height: 18),
              const Text('Рабочий стол пуст', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              const Text(
                'Добавьте нужные приложения с телефона или создайте папки для порядка.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 14, color: Colors.white60),
              ),
              const SizedBox(height: 22),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF7B61FF),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
                onPressed: () => setState(() => _showTransferSheet = true),
                icon: const Icon(Icons.add),
                label: const Text('Добавить приложения'),
              ),
            ],
          ),
        ),
      );
    }

    final totalItems = _folders.length + desktopApps.length;
    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 4,
        crossAxisSpacing: 12,
        mainAxisSpacing: 18,
        childAspectRatio: 0.78,
      ),
      itemCount: totalItems,
      itemBuilder: (context, idx) {
        if (idx < _folders.length) {
          final folder = _folders[idx];
          final folderApps = allSpaceApps.where((a) => _appFolderMap[a.packageName] == folder.id).toList();
          return _buildDesktopFolderTile(folder, folderApps);
        }
        final app = desktopApps[idx - _folders.length];
        return _buildDesktopAppTile(app);
      },
    );
  }

  Widget _buildDesktopFolderTile(SpaceFolder folder, List<AppItem> folderApps) {
    final previewApps = folderApps.take(4).toList();
    return GestureDetector(
      onTap: () => setState(() => _openedFolderId = folder.id),
      onLongPress: () => _deleteFolder(folder, folderApps),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 62,
            height: 62,
            padding: const EdgeInsets.all(7),
            decoration: BoxDecoration(
              color: Color(folder.colorValue).withOpacity(0.18),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: Color(folder.colorValue).withOpacity(0.45), width: 1.2),
            ),
            child: previewApps.isEmpty
                ? Icon(Icons.folder_outlined, color: Color(folder.colorValue), size: 28)
                : GridView.count(
                    crossAxisCount: 2,
                    crossAxisSpacing: 4,
                    mainAxisSpacing: 4,
                    physics: const NeverScrollableScrollPhysics(),
                    children: previewApps.map((a) {
                      return Opacity(
                        opacity: a.isHidden ? 0.45 : 1.0,
                        child: _buildAppIcon(a, size: 20, radius: 6),
                      );
                    }).toList(),
                  ),
          ),
          const SizedBox(height: 6),
          Text(
            folder.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: Colors.white),
          ),
        ],
      ),
    );
  }

  Widget _buildDesktopAppTile(AppItem app) {
    return GestureDetector(
      onTap: () => _launchApp(app),
      onLongPress: () => _showAppContextMenu(app),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Stack(
            clipBehavior: Clip.none,
            children: [
              Opacity(
                opacity: app.isHidden ? 0.45 : 1.0,
                child: _buildAppIcon(app, size: 60, radius: 17),
              ),
              if (app.isHidden)
                Positioned(
                  right: -3,
                  bottom: -3,
                  child: Container(
                    padding: const EdgeInsets.all(3),
                    decoration: const BoxDecoration(color: Color(0xFF1E293B), shape: BoxShape.circle),
                    child: const Icon(Icons.ac_unit, size: 12, color: Colors.lightBlueAccent),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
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
  }

  Widget _buildFolderPopupOverlay(List<AppItem> spaceApps) {
    final folder = _folders.firstWhere((f) => f.id == _openedFolderId, orElse: () => _folders.first);
    final folderApps = spaceApps.where((a) => _appFolderMap[a.packageName] == folder.id).toList();
    final anyVisible = folderApps.any((a) => !a.isHidden);

    return GestureDetector(
      onTap: () => setState(() => _openedFolderId = null),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
        child: Container(
          color: Colors.black.withOpacity(0.55),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: GestureDetector(
            onTap: () {},
            child: Container(
              width: double.infinity,
              constraints: const BoxConstraints(maxHeight: 430),
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: const Color(0xFF181624).withOpacity(0.95),
                borderRadius: BorderRadius.circular(28),
                border: Border.all(color: Color(folder.colorValue).withOpacity(0.5), width: 1.3),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: GestureDetector(
                          onTap: () => _renameFolder(folder),
                          child: Row(
                            children: [
                              Flexible(
                                child: Text(
                                  folder.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                                ),
                              ),
                              const SizedBox(width: 6),
                              const Icon(Icons.edit_outlined, size: 16, color: Colors.white54),
                            ],
                          ),
                        ),
                      ),
                      if (folderApps.isNotEmpty)
                        IconButton(
                          icon: Icon(
                            anyVisible ? Icons.visibility : Icons.visibility_off,
                            color: anyVisible ? Colors.white70 : Colors.lightBlueAccent,
                          ),
                          onPressed: () => _toggleFolderVisibility(folder, folderApps, anyVisible),
                        ),
                      IconButton(
                        icon: const Icon(Icons.add_circle_outline, color: Color(0xFF7B61FF)),
                        onPressed: () => setState(() => _showTransferSheet = true),
                      ),
                      IconButton(
                        icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
                        onPressed: () => _deleteFolder(folder, folderApps),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  if (folderApps.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 28),
                      child: Column(
                        children: [
                          Text('Папка пуста', style: TextStyle(color: Colors.white.withOpacity(0.6), fontSize: 15)),
                          const SizedBox(height: 12),
                          ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Color(folder.colorValue),
                              foregroundColor: Colors.white,
                            ),
                            onPressed: () => setState(() => _showTransferSheet = true),
                            icon: const Icon(Icons.add),
                            label: const Text('Добавить приложения'),
                          ),
                        ],
                      ),
                    )
                  else
                    Flexible(
                      child: GridView.builder(
                        shrinkWrap: true,
                        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 3,
                          crossAxisSpacing: 12,
                          mainAxisSpacing: 16,
                          childAspectRatio: 0.82,
                        ),
                        itemCount: folderApps.length,
                        itemBuilder: (context, idx) => _buildDesktopAppTile(folderApps[idx]),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        ),
    );
  }

  Widget _buildBottomDock(List<AppItem> spaceApps) {
    final dockApps = spaceApps.take(3).toList();
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFF1B1829).withOpacity(0.88),
        borderRadius: BorderRadius.circular(26),
        border: Border.all(color: Colors.white12),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceAround,
        children: [
          ...dockApps.map((app) => GestureDetector(
                onTap: () => _launchApp(app),
                onLongPress: () => _showAppContextMenu(app),
                child: Opacity(
                  opacity: app.isHidden ? 0.5 : 1.0,
                  child: _buildAppIcon(app, size: 50, radius: 15),
                ),
              )),
          GestureDetector(
            onTap: () => setState(() => _showTransferSheet = true),
            child: Container(
              width: 50,
              height: 50,
              decoration: BoxDecoration(
                color: const Color(0xFF7B61FF),
                borderRadius: BorderRadius.circular(15),
              ),
              child: const Icon(Icons.add_rounded, color: Colors.white, size: 28),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCatalogView(List<AppItem> apps) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
          child: Row(
            children: [
              IconButton(
                icon: const Icon(Icons.arrow_back_ios_new, size: 20),
                onPressed: () => setState(() {
                  _showTransferSheet = false;
                  _searchQuery = '';
                }),
              ),
              Expanded(
                child: TextField(
                  decoration: InputDecoration(
                    hintText: 'Поиск приложения для добавления...',
                    prefixIcon: const Icon(Icons.search),
                    filled: true,
                    fillColor: const Color(0xFF181624),
                    contentPadding: const EdgeInsets.symmetric(vertical: 0),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
                  ),
                  onChanged: (val) => setState(() => _searchQuery = val),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            itemCount: apps.length,
            itemBuilder: (context, index) {
              final app = apps[index];
              return Card(
                color: const Color(0xFF181624),
                margin: const EdgeInsets.only(bottom: 8),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                child: ListTile(
                  leading: _buildAppIcon(app, size: 44, radius: 13),
                  title: Text(app.name, style: const TextStyle(fontWeight: FontWeight.w500)),
                  subtitle: Text(app.packageName, style: const TextStyle(fontSize: 11, color: Colors.white38)),
                  trailing: app.installedInSpace
                      ? const Icon(Icons.check_circle, color: Color(0xFF00E676))
                      : ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF7B61FF),
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                          onPressed: () => _startMoveFlow(app),
                          child: const Text('Добавить'),
                        ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildAppIcon(AppItem app, {double size = 44, double radius = 14}) {
    if (app.iconBytes != null) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: Image.memory(app.iconBytes!, width: size, height: size, fit: BoxFit.cover),
      );
    }
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: Colors.white10, borderRadius: BorderRadius.circular(radius)),
      child: Icon(Icons.android, color: Colors.white54, size: size * 0.55),
    );
  }
}

