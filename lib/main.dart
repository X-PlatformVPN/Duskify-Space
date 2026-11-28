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
        id: map['id']?.toString() ?? 'default',
        name: map['name']?.toString() ?? 'Основное',
        category: map['category']?.toString() ?? 'Общее',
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

  bool _loading = true;
  bool _isInsideSpace = false;
  bool _hasWorkProfile = false;
  int _tabIndex = 0;
  String _searchQuery = '';
  String? _pendingMovePkg;
  String? _pendingMoveName;
  String? _pendingTargetFolderId;
  String? _movingAppName;
  String? _openedFolderId;

  List<AppItem> _apps = [];
  List<SpaceFolder> _folders = [
    SpaceFolder(id: 'default', name: 'Основное', category: 'Общее', colorValue: 0xFF7B61FF),
  ];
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
                .toList() ??
            [];
        final mapRaw = (decoded['appMap'] as Map<String, dynamic>?) ?? {};
        if (fList.isNotEmpty) {
          _folders = fList;
        }
        _appFolderMap = mapRaw.map((k, v) => MapEntry(k, v.toString()));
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
          final targetFolder = _pendingTargetFolderId ?? _folders.first.id;
          _pendingMovePkg = null;
          _pendingMoveName = null;
          _pendingTargetFolderId = null;
          _movingAppName = null;
          _appFolderMap[pkg] = targetFolder;
          await _saveFoldersState();
          await _channel.invokeMethod('setAppHidden', {'packageName': pkg, 'hidden': true});
          setState(() {
            _tabIndex = 0;
            _openedFolderId = targetFolder;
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
        title: Text('$name перенесено'),
        content: Text('Удалить оригинал «$name» с основного рабочего стола, чтобы остался только изолированный вариант?'),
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
    String selectedFolderId = _openedFolderId ?? _folders.first.id;
    final chosenId = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => AlertDialog(
          backgroundColor: const Color(0xFF181624),
          title: Text('Куда перенести ${app.name}?'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: _folders.map((folder) {
              return RadioListTile<String>(
                value: folder.id,
                groupValue: selectedFolderId,
                activeColor: Color(folder.colorValue),
                title: Text(folder.name),
                subtitle: Text(folder.category, style: const TextStyle(fontSize: 12, color: Colors.white54)),
                onChanged: (val) {
                  if (val != null) setModalState(() => selectedFolderId = val);
                },
              );
            }).toList(),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Отмена')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF7B61FF), foregroundColor: Colors.white),
              onPressed: () => Navigator.pop(ctx, selectedFolderId),
              child: const Text('Перенести'),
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
      _showSnack(nextHidden ? '${app.name} скрыто из папки Work' : '${app.name} снова видно в папке Work');
      await _refreshAll();
    }
  }

  Future<void> _toggleFolderVisibility(SpaceFolder folder, List<AppItem> folderApps, bool hideAll) async {
    for (final app in folderApps) {
      await _channel.invokeMethod('setAppHidden', {'packageName': app.packageName, 'hidden': hideAll});
    }
    _showSnack(hideAll ? 'Папка «${folder.name}» скрыта' : 'Папка «${folder.name}» показана');
    await _refreshAll();
  }

  Future<void> _showCreateFolderDialog() async {
    final nameCtrl = TextEditingController();
    String selectedCat = 'Банки';
    int selectedColor = 0xFF7B61FF;
    final categories = ['Банки', 'Работа', 'Соцсети', 'Покупки', 'Личное', 'Другое'];
    final colors = [0xFF7B61FF, 0xFF00E676, 0xFF29B6F6, 0xFFFF7043, 0xFFEC407A, 0xFFFFCA28];

    final created = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => AlertDialog(
          backgroundColor: const Color(0xFF181624),
          title: const Text('Новая папка'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: InputDecoration(
                    hintText: 'Название папки (например: Сбер и Тинькофф)',
                    filled: true,
                    fillColor: const Color(0xFF0E0D15),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                  ),
                ),
                const SizedBox(height: 16),
                const Text('Категория:', style: TextStyle(fontSize: 13, color: Colors.white70)),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: categories.map((cat) {
                    final isSel = selectedCat == cat;
                    return ChoiceChip(
                      label: Text(cat),
                      selected: isSel,
                      selectedColor: Color(selectedColor),
                      onSelected: (_) => setModalState(() => selectedCat = cat),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 16),
                const Text('Цвет папки:', style: TextStyle(fontSize: 13, color: Colors.white70)),
                const SizedBox(height: 8),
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
        category: selectedCat,
        colorValue: selectedColor,
      );
      setState(() {
        _folders.add(newFolder);
        _openedFolderId = newFolder.id;
      });
      await _saveFoldersState();
    }
  }

  Future<void> _moveAppToAnotherFolder(AppItem app) async {
    final chosenId = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF181624),
        title: Text('Переместить ${app.name}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: _folders.map((f) {
            return ListTile(
              leading: Icon(Icons.folder, color: Color(f.colorValue)),
              title: Text(f.name),
              subtitle: Text(f.category, style: const TextStyle(fontSize: 12, color: Colors.white54)),
              onTap: () => Navigator.pop(ctx, f.id),
            );
          }).toList(),
        ),
      ),
    );
    if (chosenId != null) {
      setState(() {
        _appFolderMap[app.packageName] = chosenId;
      });
      await _saveFoldersState();
      _showSnack('${app.name} перемещено');
    }
  }

  Future<void> _confirmWipeSpace() async {
    final ok = await showDialog<bool>(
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
                  'Изолированное пространство с папками по категориям для приложений без VPN.',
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
                  'Ваше изолированное пространство активно. Нажмите ниже, чтобы открыть папки.',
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
                    child: const Text('Открыть папки', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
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
            const Expanded(
              child: Text('Duskify Space', overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.bold)),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: const Color(0xFF00E676).withOpacity(0.15),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Text('Без VPN', style: TextStyle(color: Color(0xFF00E676), fontSize: 11, fontWeight: FontWeight.w600)),
            ),
            const SizedBox(width: 6),
            InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: _confirmWipeSpace,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.redAccent.withOpacity(0.15),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Text('Удалить всё', style: TextStyle(color: Colors.redAccent, fontSize: 11, fontWeight: FontWeight.w600)),
              ),
            ),
          ],
        ),
      ),
      body: Stack(
        children: [
          _tabIndex == 0 ? _buildFoldersView(spaceApps) : _buildCatalogTab(filteredAllApps),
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
            icon: Icon(Icons.folder_outlined),
            selectedIcon: Icon(Icons.folder, color: Color(0xFF7B61FF)),
            label: 'Мои папки',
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
  Widget _buildFoldersView(List<AppItem> spaceApps) {
    final defaultId = _folders.first.id;
    for (final app in spaceApps) {
      _appFolderMap.putIfAbsent(app.packageName, () => defaultId);
    }

    if (_openedFolderId != null) {
      final folder = _folders.firstWhere((f) => f.id == _openedFolderId, orElse: () => _folders.first);
      final folderApps = spaceApps.where((a) => (_appFolderMap[a.packageName] ?? defaultId) == folder.id).toList();
      final anyVisible = folderApps.any((a) => !a.isHidden);

      return Column(
        children: [
          Container(
            margin: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: const Color(0xFF181624),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: Color(folder.colorValue).withOpacity(0.4)),
            ),
            child: Row(
              children: [
                IconButton(
                  icon: const Icon(Icons.arrow_back_ios_new, size: 18),
                  onPressed: () => setState(() => _openedFolderId = null),
                ),
                Icon(Icons.folder, color: Color(folder.colorValue), size: 26),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(folder.name, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                      Text(folder.category, style: TextStyle(fontSize: 12, color: Color(folder.colorValue))),
                    ],
                  ),
                ),
                if (folderApps.isNotEmpty)
                  IconButton(
                    tooltip: anyVisible ? 'Скрыть всю папку' : 'Показать всю папку',
                    icon: Icon(
                      anyVisible ? Icons.visibility : Icons.visibility_off,
                      color: anyVisible ? Colors.white70 : Colors.lightBlueAccent,
                    ),
                    onPressed: () => _toggleFolderVisibility(folder, folderApps, anyVisible),
                  ),
                IconButton(
                  tooltip: 'Добавить сюда',
                  icon: const Icon(Icons.add_circle_outline, color: Color(0xFF7B61FF)),
                  onPressed: () => setState(() => _tabIndex = 1),
                ),
              ],
            ),
          ),
          Expanded(
            child: folderApps.isEmpty
                ? Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.folder_open, size: 56, color: Color(folder.colorValue).withOpacity(0.5)),
                        const SizedBox(height: 12),
                        const Text('В этой папке пока пусто', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                        const SizedBox(height: 16),
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(backgroundColor: Color(folder.colorValue), foregroundColor: Colors.white),
                          onPressed: () => setState(() => _tabIndex = 1),
                          icon: const Icon(Icons.add),
                          label: const Text('Перенести сюда'),
                        ),
                      ],
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    itemCount: folderApps.length,
                    itemBuilder: (context, idx) {
                      final app = folderApps[idx];
                      return Card(
                        color: const Color(0xFF181624),
                        margin: const EdgeInsets.only(bottom: 8),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                        child: ListTile(
                          onTap: () => _launchApp(app),
                          leading: Opacity(opacity: app.isHidden ? 0.45 : 1.0, child: _buildAppIcon(app, size: 44)),
                          title: Text(app.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                          subtitle: Text(
                            app.isHidden ? 'Скрыто' : 'Нажмите, чтобы открыть',
                            style: TextStyle(fontSize: 12, color: app.isHidden ? Colors.lightBlueAccent : Colors.white54),
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                tooltip: 'В другую папку',
                                icon: const Icon(Icons.drive_file_move_outline, size: 20, color: Colors.white70),
                                onPressed: () => _moveAppToAnotherFolder(app),
                              ),
                              IconButton(
                                tooltip: app.isHidden ? 'Показать' : 'Скрыть',
                                icon: Icon(
                                  app.isHidden ? Icons.visibility_off : Icons.visibility,
                                  size: 20,
                                  color: app.isHidden ? Colors.lightBlueAccent : Colors.white70,
                                ),
                                onPressed: () => _toggleFreeze(app),
                              ),
                              IconButton(
                                tooltip: 'Удалить',
                                icon: const Icon(Icons.delete_outline, size: 20, color: Colors.redAccent),
                                onPressed: () => _removeFromSpace(app),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      );
    }

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Row(
            children: [
              const Text('Папки и категории', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
              const Spacer(),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF7B61FF),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                onPressed: _showCreateFolderDialog,
                icon: const Icon(Icons.create_new_folder_outlined, size: 18),
                label: const Text('Создать папку'),
              ),
            ],
          ),
        ),
        Expanded(
          child: GridView.builder(
            padding: const EdgeInsets.all(16),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              crossAxisSpacing: 12,
              mainAxisSpacing: 12,
              childAspectRatio: 1.05,
            ),
            itemCount: _folders.length,
            itemBuilder: (context, idx) {
              final folder = _folders[idx];
              final folderApps = spaceApps.where((a) => (_appFolderMap[a.packageName] ?? defaultId) == folder.id).toList();
              return InkWell(
                borderRadius: BorderRadius.circular(18),
                onTap: () => setState(() => _openedFolderId = folder.id),
                onLongPress: folder.id == 'default'
                    ? null
                    : () async {
                        final del = await showDialog<bool>(
                          context: context,
                          builder: (ctx) => AlertDialog(
                            backgroundColor: const Color(0xFF181624),
                            title: Text('Удалить папку «${folder.name}»?'),
                            content: const Text('Приложения из неё переместятся в папку «Основное».'),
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
                              _appFolderMap[a.packageName] = 'default';
                            }
                            _folders.removeWhere((f) => f.id == folder.id);
                          });
                          await _saveFoldersState();
                        }
                      },
                child: Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xFF181624),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: Color(folder.colorValue).withOpacity(0.35)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: Color(folder.colorValue).withOpacity(0.18),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Icon(Icons.folder, color: Color(folder.colorValue), size: 24),
                          ),
                          const Spacer(),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: Color(folder.colorValue).withOpacity(0.15),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              folder.category,
                              style: TextStyle(fontSize: 10, color: Color(folder.colorValue), fontWeight: FontWeight.w600),
                            ),
                          ),
                        ],
                      ),
                      const Spacer(),
                      Text(
                        folder.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Приложений: ${folderApps.length}',
                        style: const TextStyle(fontSize: 12, color: Colors.white54),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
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
                  onPressed: () => _startMoveFlow(app),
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
