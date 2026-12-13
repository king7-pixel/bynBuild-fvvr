import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const BasharDownloaderApp());
}

const _native = MethodChannel('com.bashar.downloader/native');

class BasharDownloaderApp extends StatelessWidget {
  const BasharDownloaderApp({super.key});

  @override
  Widget build(BuildContext context) {
    const seed = Color(0xFF38BDF8);
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'BASHAR Downloader',
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF080D18),
        colorScheme: ColorScheme.fromSeed(
          seedColor: seed,
          brightness: Brightness.dark,
          surface: const Color(0xFF111827),
        ),
        cardTheme: CardTheme(
          color: const Color(0xFF111827),
          elevation: 0,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: const Color(0xFF0B1220),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: const BorderSide(color: Color(0xFF263449)),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: const BorderSide(color: Color(0xFF263449)),
          ),
        ),
      ),
      home: const HomePage(),
    );
  }
}

class DownloadItem {
  final int id;
  final String title;
  final int status;
  final int downloaded;
  final int total;
  final String? localUri;
  final int reason;

  const DownloadItem({
    required this.id,
    required this.title,
    required this.status,
    required this.downloaded,
    required this.total,
    required this.localUri,
    required this.reason,
  });

  factory DownloadItem.fromMap(Map<dynamic, dynamic> map) => DownloadItem(
    id: (map['id'] as num).toInt(),
    title: (map['title'] ?? 'Video').toString(),
    status: (map['status'] as num).toInt(),
    downloaded: (map['downloaded'] as num).toInt(),
    total: (map['total'] as num).toInt(),
    localUri: map['localUri']?.toString(),
    reason: (map['reason'] as num).toInt(),
  );

  double get progress => total > 0 ? (downloaded / total).clamp(0.0, 1.0).toDouble() : 0.0;
  bool get complete => status == 8;
  bool get failed => status == 16;
  bool get active => status == 2 || status == 4 || status == 1;
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final _url = TextEditingController();
  final List<DownloadItem> _items = [];
  Timer? _poller;
  bool _loading = false;
  String? _message;
  String _platform = 'رابط مباشر';

  static const _platforms = <String, String>{
    'Instagram': 'إنستغرام',
    'TikTok': 'تيك توك',
    'Facebook': 'فيسبوك',
    'WhatsApp': 'واتساب',
    'Snapchat': 'سناب شات',
    'X': 'إكس',
    'Direct': 'رابط مباشر',
  };

  @override
  void initState() {
    super.initState();
    _native.setMethodCallHandler((call) async {
      if (call.method == 'sharedContentReceived' && call.arguments is Map) {
        await _handleSharedContent(Map<dynamic, dynamic>.from(call.arguments as Map));
      }
    });
    _loadInitialShare();
    _refresh();
    _poller = Timer.periodic(const Duration(seconds: 2), (_) => _refresh());
  }

  Future<void> _loadInitialShare() async {
    try {
      final shared = await _native.invokeMethod<Map<dynamic, dynamic>>('getInitialShare');
      if (shared != null) await _handleSharedContent(shared);
    } catch (_) {}
  }

  Future<void> _handleSharedContent(Map<dynamic, dynamic> data) async {
    final uri = data['uri']?.toString();
    final text = data['text']?.toString();
    final mime = data['mimeType']?.toString() ?? '';
    if (uri != null && uri.isNotEmpty && mime.startsWith('video/')) {
      try {
        final result = await _native.invokeMethod<String>('saveSharedVideo', {'uri': uri});
        if (mounted) setState(() => _message = result ?? 'تم استلام الفيديو.');
      } on PlatformException catch (e) {
        if (mounted) setState(() => _message = e.message ?? 'تعذر حفظ الفيديو المشارك.');
      }
      await _refresh();
      return;
    }
    if (text != null && text.trim().isNotEmpty) _acceptSharedText(text);
  }

  void _acceptSharedText(String text) {
    final match = RegExp(r'https?://\S+', caseSensitive: false).firstMatch(text);
    final link = match?.group(0);
    if (link == null) return;
    setState(() {
      _url.text = link.replaceAll(RegExp(r'[)\],.]+$'), '');
      _platform = _detectPlatform(_url.text);
      _message = 'تم استلام الرابط. افحص نوعه قبل بدء التنزيل.';
    });
  }

  String _detectPlatform(String value) {
    final v = value.toLowerCase();
    if (v.contains('instagram.com')) return 'Instagram';
    if (v.contains('tiktok.com')) return 'TikTok';
    if (v.contains('facebook.com') || v.contains('fb.watch')) return 'Facebook';
    if (v.contains('whatsapp.com') || v.contains('wa.me')) return 'WhatsApp';
    if (v.contains('snapchat.com') || v.contains('snap.com')) return 'Snapchat';
    if (v.contains('x.com') || v.contains('twitter.com') || v.contains('t.co')) return 'X';
    return 'Direct';
  }

  Future<void> _refresh() async {
    try {
      final raw = await _native.invokeMethod<List<dynamic>>('getDownloads');
      if (!mounted || raw == null) return;
      final updated = raw
          .whereType<Map<dynamic, dynamic>>()
          .map(DownloadItem.fromMap)
          .toList();
      setState(() {
        _items
          ..clear()
          ..addAll(updated);
      });
    } catch (_) {}
  }

  bool _looksLikeDirectVideo(String value) {
    final uri = Uri.tryParse(value.trim());
    if (uri == null || !uri.hasScheme || (uri.scheme != 'https' && uri.scheme != 'http')) return false;
    final path = uri.path.toLowerCase();
    return ['.mp4', '.m4v', '.mov', '.webm', '.3gp'].any(path.endsWith);
  }

  Future<void> _startDownload() async {
    final value = _url.text.trim();
    if (!_looksLikeDirectVideo(value)) {
      setState(() {
        _message = 'هذا رابط منشور وليس ملف فيديو مباشر. لا يمكن للتطبيق استخراج الفيديو من صفحات المنصات تلقائياً. افتح المنشور واستخدم خيار التنزيل/الحفظ الرسمي، ثم شارك ملف الفيديو إلى BASHAR Downloader ليُحفظ في Downloads/BASHAR.';
      });
      return;
    }
    setState(() {
      _loading = true;
      _message = null;
    });
    try {
      final id = await _native.invokeMethod<int>('startDownload', {'url': value});
      setState(() => _message = id == null ? 'تعذر بدء التنزيل.' : 'بدأ التنزيل. ستجد الملف في مجلد Downloads.');
      await _refresh();
    } on PlatformException catch (e) {
      setState(() => _message = e.message ?? 'تعذر بدء التنزيل.');
    } catch (_) {
      setState(() => _message = 'حدث خطأ غير متوقع أثناء بدء التنزيل.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _status(DownloadItem item) {
    if (item.complete) return 'اكتمل';
    if (item.failed) return 'فشل التنزيل';
    if (item.status == 4) return 'متوقف مؤقتاً من النظام';
    if (item.status == 1) return 'جارٍ التحضير';
    if (item.status == 2) return 'جارٍ التنزيل';
    return 'الحالة غير معروفة';
  }

  String _size(int bytes) {
    if (bytes <= 0) return '—';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  @override
  void dispose() {
    _poller?.cancel();
    _url.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final active = _items.where((e) => !e.complete && !e.failed).length;
    final completed = _items.where((e) => e.complete).length;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFF080D18),
        titleSpacing: 20,
        title: const Row(
          children: [
            Icon(Icons.downloading_rounded, color: Color(0xFF38BDF8), size: 28),
            SizedBox(width: 9),
            Text('BASHAR', style: TextStyle(fontWeight: FontWeight.w900, letterSpacing: 1.4)),
            SizedBox(width: 6),
            Text('DOWNLOADER', style: TextStyle(fontSize: 11, color: Colors.white60, letterSpacing: 1)),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'تحديث',
            onPressed: _refresh,
            icon: const Icon(Icons.refresh_rounded),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 28),
          children: [
            _hero(active, completed),
            const SizedBox(height: 18),
            _downloadBox(),
            const SizedBox(height: 20),
            _platformGrid(),
            const SizedBox(height: 22),
            Row(
              children: [
                const Expanded(child: Text('التنزيلات', style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold))),
                Text('${_items.length} ملف', style: const TextStyle(color: Colors.white54, fontSize: 12)),
              ],
            ),
            const SizedBox(height: 10),
            if (_items.isEmpty) _emptyState() else ..._items.map(_downloadTile),
            const SizedBox(height: 20),
            _developerCard(),
          ],
        ),
      ),
    );
  }

  Widget _hero(int active, int completed) => Container(
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(24),
      gradient: const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFF123B5A), Color(0xFF17213A), Color(0xFF101827)],
      ),
      border: Border.all(color: const Color(0xFF245477)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('كل تنزيلاتك في مكان واحد', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800)),
        const SizedBox(height: 6),
        const Text('احفظ ملفات الفيديو التي تسمح المنصات بمشاركتها.', style: TextStyle(color: Colors.white70)),
        const SizedBox(height: 18),
        Row(
          children: [
            _stat('النشطة', '$active', Icons.downloading_rounded),
            const SizedBox(width: 10),
            _stat('المكتملة', '$completed', Icons.check_circle_outline_rounded),
          ],
        ),
      ],
    ),
  );

  Widget _stat(String label, String value, IconData icon) => Expanded(
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      decoration: BoxDecoration(color: Colors.white.withOpacity(.08), borderRadius: BorderRadius.circular(14)),
      child: Row(
        children: [
          Icon(icon, size: 19, color: const Color(0xFF7DD3FC)),
          const SizedBox(width: 8),
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(value, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            Text(label, style: const TextStyle(fontSize: 11, color: Colors.white60)),
          ]),
        ],
      ),
    ),
  );

  Widget _downloadBox() => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('رابط التحميل', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          const SizedBox(height: 12),
          TextField(
            controller: _url,
            textDirection: TextDirection.ltr,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(
              hintText: 'https://example.com/video.mp4',
              prefixIcon: Icon(Icons.link_rounded),
            ),
            onChanged: (v) => setState(() => _platform = _detectPlatform(v)),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              const Icon(Icons.public_rounded, size: 16, color: Color(0xFF7DD3FC)),
              const SizedBox(width: 7),
              Text('المصدر: ${_platforms[_platform] ?? 'رابط مباشر'}', style: const TextStyle(color: Colors.white70, fontSize: 12)),
            ],
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            height: 50,
            child: FilledButton.icon(
              onPressed: _loading ? null : _startDownload,
              icon: _loading
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.download_rounded),
              label: Text(_loading ? 'جارٍ بدء التنزيل...' : 'تنزيل الملف'),
            ),
          ),
          if (_message != null) ...[
            const SizedBox(height: 12),
            Text(_message!, style: const TextStyle(color: Color(0xFFBAE6FD), fontSize: 12, height: 1.5)),
          ],
          const SizedBox(height: 8),
          const Text(
            'يمكنك لصق رابط ملف فيديو مباشر، أو مشاركة ملف فيديو محفوظ من أي تطبيق إلى BASHAR Downloader. روابط المنشورات تُحفظ عبر خيار المنصة الرسمي ثم المشاركة.',
            style: TextStyle(color: Colors.white54, fontSize: 11, height: 1.5),
          ),
        ],
      ),
    ),
  );

  Widget _platformGrid() {
    const entries = [
      ('Instagram', Icons.camera_alt_outlined),
      ('TikTok', Icons.music_note_rounded),
      ('Facebook', Icons.facebook_rounded),
      ('WhatsApp', Icons.chat_rounded),
      ('Snapchat', Icons.camera_alt_rounded),
      ('X', Icons.alternate_email_rounded),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('منصات التواصل', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        const SizedBox(height: 10),
        GridView.count(
          crossAxisCount: 3,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 9,
          crossAxisSpacing: 9,
          childAspectRatio: 1.55,
          children: entries.map((e) => Container(
            decoration: BoxDecoration(
              color: const Color(0xFF111827),
              borderRadius: BorderRadius.circular(15),
              border: Border.all(color: const Color(0xFF263449)),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(e.$2, color: const Color(0xFF7DD3FC), size: 21),
                const SizedBox(height: 5),
                Text(_platforms[e.$1]!, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600)),
              ],
            ),
          )).toList(),
        ),
      ],
    );
  }

  Widget _downloadTile(DownloadItem item) => Card(
    margin: const EdgeInsets.only(bottom: 9),
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        children: [
          Row(
            children: [
              Container(
                width: 42, height: 42,
                decoration: BoxDecoration(color: const Color(0xFF123B5A), borderRadius: BorderRadius.circular(12)),
                child: const Icon(Icons.video_file_rounded, color: Color(0xFF7DD3FC)),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(item.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 3),
                    Text(_status(item), style: const TextStyle(color: Colors.white60, fontSize: 11)),
                  ],
                ),
              ),
              Text(item.complete ? _size(item.total) : '${(item.progress * 100).round()}%',
                style: const TextStyle(fontSize: 12, color: Color(0xFF7DD3FC))),
            ],
          ),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: LinearProgressIndicator(
              value: item.total > 0 ? item.progress : (item.complete ? 1 : null),
              minHeight: 6,
              backgroundColor: const Color(0xFF263449),
            ),
          ),
          if (!item.complete && !item.failed) ...[
            const SizedBox(height: 7),
            Align(
              alignment: Alignment.centerLeft,
              child: Text('${_size(item.downloaded)} / ${_size(item.total)}', style: const TextStyle(color: Colors.white54, fontSize: 10)),
            ),
          ],
        ],
      ),
    ),
  );

  Widget _emptyState() => Container(
    padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 18),
    decoration: BoxDecoration(
      color: const Color(0xFF111827),
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: const Color(0xFF263449)),
    ),
    child: const Column(
      children: [
        Icon(Icons.cloud_download_outlined, size: 38, color: Colors.white38),
        SizedBox(height: 9),
        Text('لا توجد تنزيلات بعد', style: TextStyle(fontWeight: FontWeight.bold)),
        SizedBox(height: 4),
        Text('الصق رابط ملف فيديو مباشر أو شارك ملف فيديو إلى التطبيق.', style: TextStyle(color: Colors.white54, fontSize: 11)),
      ],
    ),
  );

  Future<void> _openContact(String url) async {
    try {
      await _native.invokeMethod<bool>('openUrl', url);
    } catch (_) {
      if (mounted) setState(() => _message = 'تعذر فتح رابط التواصل على هذا الجهاز.');
    }
  }

  Widget _developerCard() => Card(
    child: Padding(
      padding: const EdgeInsets.all(15),
      child: Column(
        children: [
          const Row(
            children: [
              CircleAvatar(backgroundColor: Color(0xFF123B5A), child: Icon(Icons.code_rounded, color: Color(0xFF7DD3FC))),
              SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('تطوير وبرمجة BASHAR', style: TextStyle(fontWeight: FontWeight.bold)),
                  SizedBox(height: 3),
                  Text('BASHAR Downloader • إصدار 1.1.0', style: TextStyle(color: Colors.white54, fontSize: 11)),
                ]),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _openContact('https://wa.me/967773332124'),
                  icon: const Icon(Icons.chat_rounded, size: 17),
                  label: const Text('واتساب'),
                ),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _openContact('https://www.instagram.com/sjn5t?gwpx=OTA0N2N1c250dGU3'),
                  icon: const Icon(Icons.camera_alt_outlined, size: 17),
                  label: const Text('إنستغرام'),
                ),
              ),
            ],
          ),
        ],
      ),
    ),
  );

}
