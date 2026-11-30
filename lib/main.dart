import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
  ));
  runApp(const MiniBudgetApp());
}

class MiniBudgetApp extends StatelessWidget {
  const MiniBudgetApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Chi Tiêu Mini',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF0B0E14),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFF38BDF8),
          secondary: Color(0xFF34D399),
          surface: Color(0xFF151A24),
        ),
      ),
      home: const BudgetScreen(),
    );
  }
}

class SpendItem {
  final String id;
  final double amount;
  final String note;
  final DateTime time;

  SpendItem({
    required this.id,
    required this.amount,
    required this.note,
    required this.time,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'amount': amount,
        'note': note,
        'time': time.toIso8601String(),
      };

  factory SpendItem.fromJson(Map<String, dynamic> json) => SpendItem(
        id: json['id'] ?? '',
        amount: (json['amount'] as num?)?.toDouble() ?? 0.0,
        note: json['note'] ?? '',
        time: DateTime.tryParse(json['time'] ?? '') ?? DateTime.now(),
      );
}

class BudgetScreen extends StatefulWidget {
  const BudgetScreen({super.key});

  @override
  State<BudgetScreen> createState() => _BudgetScreenState();
}

class _BudgetScreenState extends State<BudgetScreen> {
  static const MethodChannel _channel =
      MethodChannel('com.example.xiaomi_mini_budget/native');

  final GlobalKey _miniCardKey = GlobalKey();
  final NumberFormat _fmt = NumberFormat('#,###', 'vi_VN');

  double _availableMoney = 0; // Số tiền hiện có (điền tay)
  double _monthlySavingGoal = 0; // Mục tiêu tiết kiệm tháng này (điền tay)
  String _totalSavingText = '0 đ'; // Tổng tiết kiệm (điền chữ)
  double _debtAmount = 0; // Số tiền đang nợ (điền tay)
  List<SpendItem> _spends = []; // Danh sách từng lần chi tiêu

  double _posXRatio = 0.5;
  double _posYRatio = 0.72;
  String? _customBgPath;
  String _statusMsg = 'Chưa đồng bộ màn hình khóa';
  bool _isSyncing = false;

  double get _totalSpent =>
      _spends.fold(0.0, (sum, item) => sum + item.amount);

  double get _remainingMoney => _availableMoney - _totalSpent;

  @override
  void initState() {
    super.initState();
    _loadLocalData();
  }

  Future<File> _getStorageFile() async {
    String dirPath = Directory.systemTemp.path;
    try {
      final res = await _channel.invokeMethod<String>('getDataDir');
      if (res != null && res.isNotEmpty) dirPath = res;
    } catch (_) {}
    return File('$dirPath/mini_budget_data.json');
  }

  Future<void> _loadLocalData() async {
    try {
      final file = await _getStorageFile();
      if (await file.exists()) {
        final raw = jsonDecode(await file.readAsString());
        setState(() {
          _availableMoney = (raw['availableMoney'] as num?)?.toDouble() ?? 0.0;
          _monthlySavingGoal =
              (raw['monthlySavingGoal'] as num?)?.toDouble() ?? 0.0;
          _totalSavingText = raw['totalSavingText'] ?? '0 đ';
          _debtAmount = (raw['debtAmount'] as num?)?.toDouble() ?? 0.0;
          _posXRatio = (raw['posXRatio'] as num?)?.toDouble() ?? 0.5;
          _posYRatio = (raw['posYRatio'] as num?)?.toDouble() ?? 0.72;
          _customBgPath = raw['customBgPath'];
          _statusMsg = raw['statusMsg'] ?? 'Đã tải dữ liệu';
          final list = raw['spends'] as List? ?? [];
          _spends = list.map((e) => SpendItem.fromJson(e)).toList();
        });
      }
    } catch (_) {}
  }

  Future<void> _saveAndSync({bool syncLockScreen = true}) async {
    try {
      final file = await _getStorageFile();
      final payload = {
        'availableMoney': _availableMoney,
        'monthlySavingGoal': _monthlySavingGoal,
        'totalSavingText': _totalSavingText,
        'debtAmount': _debtAmount,
        'posXRatio': _posXRatio,
        'posYRatio': _posYRatio,
        'customBgPath': _customBgPath,
        'statusMsg': _statusMsg,
        'spends': _spends.map((e) => e.toJson()).toList(),
      };
      await file.writeAsString(jsonEncode(payload), flush: true);
    } catch (_) {}

    if (syncLockScreen) {
      await _pushMiniCardToLockScreen();
    }
  }

  Future<void> _pushMiniCardToLockScreen() async {
    if (_isSyncing) return;
    setState(() => _isSyncing = true);

    try {
      await Future.delayed(const Duration(milliseconds: 120));
      final boundary = _miniCardKey.currentContext?.findRenderObject()
          as RenderRepaintBoundary?;
      if (boundary == null) return;

      final ui.Image image = await boundary.toImage(pixelRatio: 3.0);
      final ByteData? byteData =
          await image.toByteData(format: ui.ImageByteFormat.png);
      if (byteData == null) return;

      final Uint8List pngBytes = byteData.buffer.asUint8List();
      final tempFile =
          File('${Directory.systemTemp.path}/mini_lock_card.png');
      await tempFile.writeAsBytes(pngBytes, flush: true);

      final result = await _channel.invokeMapMethod<String, dynamic>(
        'applyMiniCardToLockScreen',
        {
          'cardPath': tempFile.path,
          'bgPath': _customBgPath ?? '',
          'posXRatio': _posXRatio,
          'posYRatio': _posYRatio,
        },
      );

      final ok = result?['ok'] == true;
      final msg = result?['msg']?.toString() ?? 'Đã cập nhật';
      final timeStr = DateFormat('HH:mm dd/MM').format(DateTime.now());

      if (mounted) {
        setState(() {
          _statusMsg = ok ? '$msg ($timeStr)' : msg;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(_statusMsg),
            backgroundColor:
                ok ? const Color(0xFF059669) : const Color(0xFFDC2626),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _statusMsg = 'Lỗi đồng bộ: $e');
      }
    } finally {
      if (mounted) setState(() => _isSyncing = false);
    }
  }

  String _money(double v) => '${_fmt.format(v.round())} đ';

  void _openEditMainInfoSheet() {
    final availCtrl = TextEditingController(
        text: _availableMoney > 0 ? _availableMoney.round().toString() : '');
    final goalCtrl = TextEditingController(
        text: _monthlySavingGoal > 0
            ? _monthlySavingGoal.round().toString()
            : '');
    final totalSaveCtrl = TextEditingController(
        text: _totalSavingText == '0 đ' ? '' : _totalSavingText);
    final debtCtrl = TextEditingController(
        text: _debtAmount > 0 ? _debtAmount.round().toString() : '');

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF151A24),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(
          left: 20,
          right: 20,
          top: 20,
          bottom: MediaQuery.of(ctx).viewInsets.bottom + 24,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Cập nhật thông tin tài chính',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: availCtrl,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: '1. Số tiền hiện có (điền số)',
                  hintText: 'Ví dụ: 15000000',
                  suffixText: 'VNĐ',
                  filled: true,
                  fillColor: const Color(0xFF0B0E14),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: goalCtrl,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: '2. Mục tiêu tiết kiệm tháng này (điền số)',
                  hintText: 'Ví dụ: 5000000',
                  suffixText: 'VNĐ',
                  filled: true,
                  fillColor: const Color(0xFF0B0E14),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: totalSaveCtrl,
                keyboardType: TextInputType.text,
                decoration: InputDecoration(
                  labelText: '3. Tổng tiết kiệm (điền chữ tự do)',
                  hintText: 'Ví dụ: 120 triệu + 2 chỉ vàng',
                  filled: true,
                  fillColor: const Color(0xFF0B0E14),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: debtCtrl,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: '4. Số tiền đang nợ (điền số)',
                  hintText: 'Ví dụ: 3000000',
                  suffixText: 'VNĐ',
                  filled: true,
                  fillColor: const Color(0xFF0B0E14),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
              const SizedBox(height: 18),
              SizedBox(
                width: double.infinity,
                height: 50,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF38BDF8),
                    foregroundColor: Colors.black,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14)),
                  ),
                  onPressed: () {
                    setState(() {
                      final rawAvail = availCtrl.text
                          .replaceAll(RegExp(r'[^0-9]'), '');
                      final rawGoal = goalCtrl.text
                          .replaceAll(RegExp(r'[^0-9]'), '');
                      final rawDebt = debtCtrl.text
                          .replaceAll(RegExp(r'[^0-9]'), '');
                      _availableMoney = double.tryParse(rawAvail) ?? 0.0;
                      _monthlySavingGoal = double.tryParse(rawGoal) ?? 0.0;
                      _totalSavingText = totalSaveCtrl.text.trim().isEmpty
                          ? '0 đ'
                          : totalSaveCtrl.text.trim();
                      _debtAmount = double.tryParse(rawDebt) ?? 0.0;
                    });
                    Navigator.pop(ctx);
                    _saveAndSync(syncLockScreen: true);
                  },
                  child: const Text(
                    'Lưu & Cập nhật khung màn hình khóa',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _openAddSpendSheet() {
    final amountCtrl = TextEditingController();
    final noteCtrl = TextEditingController();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF151A24),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(
          left: 20,
          right: 20,
          top: 20,
          bottom: MediaQuery.of(ctx).viewInsets.bottom + 24,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Thêm khoản đã dùng',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: amountCtrl,
              autofocus: true,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: 'Số tiền chi lần này (VNĐ)',
                hintText: 'Ví dụ: 65000',
                suffixText: 'VNĐ',
                filled: true,
                fillColor: const Color(0xFF0B0E14),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: noteCtrl,
              decoration: InputDecoration(
                labelText: 'Nội dung chi (tùy chọn)',
                hintText: 'Ăn sáng, cà phê, đổ xăng...',
                filled: true,
                fillColor: const Color(0xFF0B0E14),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
            const SizedBox(height: 18),
            SizedBox(
              width: double.infinity,
              height: 50,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF34D399),
                  foregroundColor: Colors.black,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14)),
                ),
                onPressed: () {
                  final raw = amountCtrl.text
                      .replaceAll(RegExp(r'[^0-9]'), '');
                  final amt = double.tryParse(raw) ?? 0.0;
                  if (amt <= 0) return;

                  setState(() {
                    _spends.insert(
                      0,
                      SpendItem(
                        id: DateTime.now().millisecondsSinceEpoch.toString(),
                        amount: amt,
                        note: noteCtrl.text.trim().isEmpty
                            ? 'Khoản chi'
                            : noteCtrl.text.trim(),
                        time: DateTime.now(),
                      ),
                    );
                  });
                  Navigator.pop(ctx);
                  _saveAndSync(syncLockScreen: true);
                },
                child: const Text(
                  'Cộng vào tổng đã dùng & Đẩy màn khóa',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _openPositionAndBgSheet() {
    final bgPathCtrl = TextEditingController(text: _customBgPath ?? '');
    double tempX = _posXRatio;
    double tempY = _posYRatio;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF151A24),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => Padding(
          padding: EdgeInsets.only(
            left: 20,
            right: 20,
            top: 20,
            bottom: MediaQuery.of(ctx).viewInsets.bottom + 24,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Vị trí khung 4x3cm & Hình nền khóa',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 10),
              const Text(
                'Mặc định app tự lấy lại hình nền khóa hiện tại của Xiaomi 15 và dán khung nhỏ 4x3cm đè lên. Nếu HyperOS ẩn nền cũ, bạn có thể nhập đường dẫn ảnh nền gốc bên dưới:',
                style: TextStyle(color: Colors.white60, fontSize: 12),
              ),
              const SizedBox(height: 14),
              Text('Vị trí ngang: ${(tempX * 100).round()}% (50% = giữa)',
                  style: const TextStyle(fontSize: 13)),
              Slider(
                value: tempX,
                min: 0.0,
                max: 1.0,
                onChanged: (v) => setModalState(() => tempX = v),
              ),
              Text(
                  'Vị trí dọc từ trên xuống: ${(tempY * 100).round()}% (72% = nửa dưới)',
                  style: const TextStyle(fontSize: 13)),
              Slider(
                value: tempY,
                min: 0.15,
                max: 0.92,
                onChanged: (v) => setModalState(() => tempY = v),
              ),
              TextField(
                controller: bgPathCtrl,
                decoration: InputDecoration(
                  labelText: 'Đường dẫn ảnh nền khóa gốc (tùy chọn)',
                  hintText: '/storage/emulated/0/DCIM/Camera/anh_nen.jpg',
                  filled: true,
                  fillColor: const Color(0xFF0B0E14),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF38BDF8),
                    foregroundColor: Colors.black,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14)),
                  ),
                  onPressed: () {
                    setState(() {
                      _posXRatio = tempX;
                      _posYRatio = tempY;
                      _customBgPath = bgPathCtrl.text.trim().isEmpty
                          ? null
                          : bgPathCtrl.text.trim();
                    });
                    Navigator.pop(ctx);
                    _saveAndSync(syncLockScreen: true);
                  },
                  child: const Text('Áp dụng vị trí & Cập nhật màn khóa',
                      style: TextStyle(fontWeight: FontWeight.bold)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _resetAll() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF151A24),
        title: const Text('Đặt lại toàn bộ chi tiêu tháng?'),
        content: const Text(
            'Xóa lịch sử các lần đã dùng về 0 đ (giữ nguyên mục tiêu, tổng tiết kiệm & số tiền đang nợ).'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Hủy')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent),
            onPressed: () {
              setState(() => _spends.clear());
              Navigator.pop(ctx);
              _saveAndSync(syncLockScreen: true);
            },
            child: const Text('Đặt lại', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFF0B0E14),
        elevation: 0,
        title: const Text('Chi Tiêu Cá Nhân',
            style: TextStyle(fontWeight: FontWeight.bold)),
        actions: [
          IconButton(
            tooltip: 'Vị trí khung & Hình nền',
            onPressed: _openPositionAndBgSheet,
            icon: const Icon(Icons.wallpaper_rounded, color: Colors.white70),
          ),
          IconButton(
            tooltip: 'Nhập số tiền hiện có / Mục tiêu / Tiết kiệm / Nợ',
            onPressed: _openEditMainInfoSheet,
            icon: const Icon(Icons.edit_note_rounded,
                color: Color(0xFF38BDF8), size: 28),
          ),
          IconButton(
            tooltip: 'Đặt lại chi tiêu',
            onPressed: _resetAll,
            icon: const Icon(Icons.refresh_rounded, color: Colors.white70),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
        children: [
          Center(
            child: Column(
              children: [
                const Text(
                  'XEM TRƯỚC KHUNG NHỎ 4cm × 3cm TRÊN MÀN HÌNH KHÓA',
                  style: TextStyle(
                      color: Colors.white54,
                      fontSize: 11,
                      letterSpacing: 0.8),
                ),
                const SizedBox(height: 8),
                RepaintBoundary(
                  key: _miniCardKey,
                  child: _buildMiniLockScreenCard(),
                ),
                const SizedBox(height: 10),
                TextButton.icon(
                  onPressed: _isSyncing ? null : _pushMiniCardToLockScreen,
                  icon: Icon(
                    _isSyncing ? Icons.sync : Icons.lock_outline_rounded,
                    size: 16,
                    color: const Color(0xFF38BDF8),
                  ),
                  label: Text(
                    _isSyncing
                        ? 'Đang cập nhật màn hình khóa...'
                        : 'Đẩy khung này lên Màn hình khóa ngay',
                    style: const TextStyle(
                        color: Color(0xFF38BDF8), fontWeight: FontWeight.w600),
                  ),
                ),
                Text(
                  _statusMsg,
                  textAlign: TextAlign.center,
                  style:
                      const TextStyle(color: Color(0xFF34D399), fontSize: 11),
                ),
              ],
            ),
          ),

          const SizedBox(height: 16),

          // Bảng 6 chỉ số quản lý trong app
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: const Color(0xFF151A24),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: const Color(0xFF232B3A)),
            ),
            child: Column(
              children: [
                _buildInfoRow(
                  '1. Số tiền hiện có',
                  _money(_availableMoney),
                  const Color(0xFF38BDF8),
                  onTap: _openEditMainInfoSheet,
                ),
                const Divider(color: Color(0xFF232B3A), height: 20),
                _buildInfoRow(
                  '2. Tổng số tiền đã dùng',
                  _money(_totalSpent),
                  const Color(0xFFF59E0B),
                  onTap: _openAddSpendSheet,
                ),
                const Divider(color: Color(0xFF232B3A), height: 20),
                _buildInfoRow(
                  '3. Số tiền còn lại (Có - Đã dùng)',
                  _money(_remainingMoney),
                  _remainingMoney < 0
                      ? Colors.redAccent
                      : const Color(0xFF34D399),
                ),
                const Divider(color: Color(0xFF232B3A), height: 20),
                _buildInfoRow(
                  '4. Mục tiêu tiết kiệm tháng này',
                  _money(_monthlySavingGoal),
                  const Color(0xFFA78BFA),
                  onTap: _openEditMainInfoSheet,
                ),
                const Divider(color: Color(0xFF232B3A), height: 20),
                _buildInfoRow(
                  '5. Tổng tiết kiệm',
                  _totalSavingText,
                  const Color(0xFF34D399),
                  onTap: _openEditMainInfoSheet,
                ),
                const Divider(color: Color(0xFF232B3A), height: 20),
                _buildInfoRow(
                  '6. Số tiền đang nợ',
                  _money(_debtAmount),
                  const Color(0xFFF87171),
                  onTap: _openEditMainInfoSheet,
                ),
              ],
            ),
          ),

          const SizedBox(height: 18),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'CÁC LẦN ĐÃ DÙNG (${_spends.length})',
                style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 13,
                    fontWeight: FontWeight.bold),
              ),
              TextButton(
                onPressed: _openEditMainInfoSheet,
                child: const Text('Sửa tiền có / Tiết kiệm / Nợ'),
              ),
            ],
          ),

          if (_spends.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 20),
              child: Center(
                child: Text(
                  'Chưa có lần chi tiêu nào. Bấm "+ Nhập đã dùng" bên dưới.',
                  style: TextStyle(color: Colors.white38, fontSize: 13),
                ),
              ),
            )
          else
            ..._spends.map((item) => Dismissible(
                  key: Key(item.id),
                  direction: DismissDirection.endToStart,
                  background: Container(
                    alignment: Alignment.centerRight,
                    padding: const EdgeInsets.only(right: 16),
                    margin: const EdgeInsets.only(bottom: 8),
                    decoration: BoxDecoration(
                      color: Colors.redAccent,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(Icons.delete, color: Colors.white),
                  ),
                  onDismissed: (_) {
                    setState(() => _spends.removeWhere((e) => e.id == item.id));
                    _saveAndSync(syncLockScreen: true);
                  },
                  child: Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 11),
                    decoration: BoxDecoration(
                      color: const Color(0xFF151A24),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFF1E2636)),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(item.note,
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                      fontSize: 14)),
                              Text(
                                DateFormat('HH:mm - dd/MM/yyyy')
                                    .format(item.time),
                                style: const TextStyle(
                                    color: Colors.white54, fontSize: 11),
                              ),
                            ],
                          ),
                        ),
                        Text(
                          '-${_money(item.amount)}',
                          style: const TextStyle(
                            color: Color(0xFFF59E0B),
                            fontWeight: FontWeight.bold,
                            fontSize: 14,
                          ),
                        ),
                      ],
                    ),
                  ),
                )),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _openAddSpendSheet,
        backgroundColor: const Color(0xFF34D399),
        foregroundColor: Colors.black,
        icon: const Icon(Icons.add_rounded),
        label: const Text('Nhập đã dùng',
            style: TextStyle(fontWeight: FontWeight.bold)),
      ),
    );
  }

  Widget _buildInfoRow(String label, String value, Color valueColor,
      {VoidCallback? onTap}) {
    return InkWell(
      onTap: onTap,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Text(label,
                style: const TextStyle(color: Colors.white70, fontSize: 13)),
          ),
          const SizedBox(width: 8),
          Text(
            value,
            style: TextStyle(
              color: valueColor,
              fontWeight: FontWeight.bold,
              fontSize: 15,
            ),
          ),
          if (onTap != null) ...[
            const SizedBox(width: 4),
            const Icon(Icons.chevron_right, size: 16, color: Colors.white38),
          ]
        ],
      ),
    );
  }

  /// Khung nhỏ cố định kích thước 4cm x 3cm (241 x 181 logical px -> render x3.0 = 723 x 543 px trên Xiaomi 15)
  /// Cỡ chữ thu gọn vừa vặn để hiển thị đủ 5 dòng thông tin trên màn hình khóa mà không đổi kích thước khung:
  /// 1. Tổng tiền có | 2. Đã dùng | 3. Mục tiêu TK tháng | 4. Tổng tiết kiệm | 5. Đang nợ
  Widget _buildMiniLockScreenCard() {
    return Container(
      width: 241,
      height: 181,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: const Color(0xD90E131D),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0x6638BDF8), width: 1.1),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'TÀI CHÍNH CÁ NHÂN',
                style: TextStyle(
                  color: Color(0xFF38BDF8),
                  fontSize: 7.5,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 0.6,
                ),
              ),
              Text(
                DateFormat('dd/MM').format(DateTime.now()),
                style: const TextStyle(color: Colors.white54, fontSize: 7.5),
              ),
            ],
          ),
          _buildMiniLine(
            'Tổng tiền có:',
            _money(_availableMoney),
            Colors.white,
          ),
          _buildMiniLine(
            'Đã dùng:',
            _money(_totalSpent),
            const Color(0xFFFBBF24),
          ),
          _buildMiniLine(
            'Mục tiêu TK tháng:',
            _money(_monthlySavingGoal),
            const Color(0xFFC4B5FD),
          ),
          _buildMiniLine(
            'Tổng tiết kiệm:',
            _totalSavingText,
            const Color(0xFF34D399),
          ),
          _buildMiniLine(
            'Đang nợ:',
            _money(_debtAmount),
            const Color(0xFFF87171),
          ),
        ],
      ),
    );
  }

  Widget _buildMiniLine(String label, String val, Color valColor) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: const TextStyle(
            color: Colors.white70,
            fontSize: 8.8,
            fontWeight: FontWeight.w500,
          ),
        ),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            val,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.right,
            style: TextStyle(
              color: valColor,
              fontSize: 9.2,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
      ],
    );
  }
}
