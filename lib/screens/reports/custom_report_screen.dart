import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:intl/intl.dart';
import '../../data/database_helper_wrapper.dart';
import '../../utils/report_data/daily_custom_report_loader.dart';
import '../../utils/display_settings_helper.dart';
import '../../utils/thermal_printer_manager.dart';
import '../../utils/usb_printer_manager.dart';
import '../../utils/print_counter_helper.dart';
import '../../utils/custom_report_pdf_generator.dart';
import '../../utils/pdf_export_helper.dart';
import '../../utils/navigation_helper.dart';
import '../../screens/settings/thermal_printer_screen.dart';
import '../../screens/settings/usb_printer_screen.dart';
import '../../screens/payments/payment_receipt_screen.dart';
import '../../widgets/quick_access_sidebar.dart';
import '../../navigation/sidebar_scaffold.dart';

class CustomReportScreen extends StatefulWidget {
  const CustomReportScreen({super.key});

  @override
  CustomReportScreenState createState() => CustomReportScreenState();
}

class CustomReportScreenState extends State<CustomReportScreen>
    with SingleTickerProviderStateMixin {
  final DatabaseHelperWrapper db = DatabaseHelperWrapper();

  // Report view tabs
  static const List<String> _tabLabels = [
    'Full Report',
    'Income & Expenses',
    'Expenses Only',
    'School Fees Only',
    'Fees + Income/Expenses',
    'Stock & Sales Only',
  ];
  late TabController _tabController;
  int _reportTab = 0;

  // Section visibility derived from active tab
  bool get _showIncome    => _reportTab == 0 || _reportTab == 1 || _reportTab == 4;
  bool get _showPayments  => _reportTab == 0 || _reportTab == 3 || _reportTab == 4;
  bool get _showExpenses  => _reportTab == 0 || _reportTab == 1 || _reportTab == 2 || _reportTab == 4;
  bool get _showStockSales => _reportTab == 0 || _reportTab == 5;

  DateTime _startDate = DateTime.now();
  DateTime _endDate = DateTime.now();
  String _activePreset = 'week';

  double cashTotal = 0;
  double posTotal = 0;
  double transferTotal = 0;
  double totalIncome = 0;

  String? activeTerm;
  String? activeSession;

  bool loading = false;
  List<Map<String, dynamic>> paymentDetails = [];
  Map<String, dynamic>? _school;
  Map<String, dynamic>? _currentUser;
  int _paymentTabIndex = 0;
  int _methodTabIndex = 0;

  // Expense tracking
  double expenseCashTotal = 0;
  double expensePosTotal = 0;
  double expenseTransferTotal = 0;
  double totalExpenses = 0;
  Map<String, double> expenseCategoryTotals = {};
  List<Map<String, dynamic>> expenseDetails = [];

  // Stock & Sales tracking
  List<Map<String, dynamic>> stockSummary = [];
  List<Map<String, dynamic>> salesDetails = [];
  List<Map<String, dynamic>> salesDebtors = [];
  double salesCashTotal = 0;
  double salesPosTotal = 0;
  double salesTransferTotal = 0;
  double totalSales = 0;
  double totalSalesDebt = 0;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: _tabLabels.length, vsync: this);
    _tabController.addListener(() {
      if (!_tabController.indexIsChanging) {
        setState(() => _reportTab = _tabController.index);
      }
    });
    _applyPreset('week');
    _loadCurrentUser();
  }

  Future<void> _loadCurrentUser() async {
    final prefs = await SharedPreferences.getInstance();
    final userType = prefs.getString('userType') ?? 'bursar';
    final userId = prefs.getInt('userId') ?? 0;
    final username = prefs.getString('username') ?? 'User';

    if (mounted) {
      setState(() {
        _currentUser = {
          'id': userId,
          'userType': userType,
          'username': username,
        };
      });
    }
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  // -----------------------------------------------------------
  // PRESETS
  // -----------------------------------------------------------
  Future<void> _applyPreset(String preset) async {
    final now = DateTime.now();

    if (preset == 'week') {
      final monday = now.subtract(Duration(days: now.weekday - 1));
      _startDate = DateTime(monday.year, monday.month, monday.day);
      _endDate = _startDate.add(const Duration(days: 6));
    } else if (preset == 'month') {
      _startDate = DateTime(now.year, now.month, 1);
      _endDate = DateTime(now.year, now.month + 1, 0);
    } else if (preset == 'custom') {
      final picked = await showDateRangePicker(
        context: context,
        firstDate: DateTime(2020),
        lastDate: DateTime.now().add(const Duration(days: 365)),
        initialDateRange: DateTimeRange(start: _startDate, end: _endDate),
      );
      if (picked == null) return;
      _startDate = picked.start;
      _endDate = picked.end;
    }

    setState(() => _activePreset = preset);
    await _loadCustomReport();
  }

  // -----------------------------------------------------------
  // LOAD CUSTOM REPORT
  // -----------------------------------------------------------
  Future<void> _loadCustomReport() async {
    if (!mounted) return;

    setState(() => loading = true);

    final r = await loadDailyCustomReportData(startDate: _startDate, endDate: _endDate);

    activeTerm = r.activeTerm;
    activeSession = r.activeSession;
    _school = r.school;

    cashTotal = r.cashTotal;
    posTotal = r.posTotal;
    transferTotal = r.transferTotal;
    totalIncome = r.totalIncome;
    paymentDetails = r.paymentDetails;
    _paymentTabIndex = 0;
    _methodTabIndex = 0;

    expenseCashTotal = r.expenseCashTotal;
    expensePosTotal = r.expensePosTotal;
    expenseTransferTotal = r.expenseTransferTotal;
    totalExpenses = r.totalExpenses;
    expenseCategoryTotals = r.expenseCategoryTotals;
    expenseDetails = r.expenseDetails;

    salesCashTotal = r.salesCashTotal;
    salesPosTotal = r.salesPosTotal;
    salesTransferTotal = r.salesTransferTotal;
    totalSales = r.totalSales;
    totalSalesDebt = r.totalSalesDebt;
    salesDetails = r.salesDetails;
    stockSummary = r.stockSummary;
    salesDebtors = r.salesDebtors;

    if (mounted) {
      setState(() => loading = false);
    }
  }

  List<String> get _paymentCategories {
    final seen = <String>{};
    final cats = <String>['All'];
    for (final p in paymentDetails) {
      final cat = p['paymentFor']?.toString() ?? 'School Fees';
      if (seen.add(cat)) cats.add(cat);
    }
    return cats;
  }

  // Payment method filter tabs: All, Cash, Transfer, POS
  static const List<String> _methodCategories = ['All', 'Cash', 'Transfer', 'POS'];

  List<Map<String, dynamic>> get _filteredPayments {
    final cats = _paymentCategories;
    var result = paymentDetails;
    if (_paymentTabIndex != 0 && _paymentTabIndex < cats.length) {
      final selected = cats[_paymentTabIndex];
      result = result.where((p) => (p['paymentFor'] ?? 'School Fees') == selected).toList();
    }
    if (_methodTabIndex != 0 && _methodTabIndex < _methodCategories.length) {
      final selectedMethod = _methodCategories[_methodTabIndex].toUpperCase();
      result = result.where((p) {
        final method = (p['method'] ?? '').toString().toUpperCase();
        if (selectedMethod == 'TRANSFER') {
          return method == 'TRANSFER' || method == 'BANK TRANSFER';
        }
        return method == selectedMethod;
      }).toList();
    }
    return result;
  }

  String get _rangeLabel {
    return '${DateFormat('MMM d, yyyy').format(_startDate)} - ${DateFormat('MMM d, yyyy').format(_endDate)}';
  }

  List<Map<String, dynamic>> _getBankAccounts() {
    if (_school == null) return [];
    final accounts = <Map<String, dynamic>>[];
    for (int i = 1; i <= 3; i++) {
      final bankName = _school!['bankName$i']?.toString() ?? '';
      final accNum = _school!['accountNumber$i']?.toString() ?? '';
      final accName = _school!['accountName$i']?.toString() ?? '';
      if (bankName.isNotEmpty && accNum.isNotEmpty) {
        accounts.add({'bankName': bankName, 'accountNumber': accNum, 'accountName': accName});
      }
    }
    return accounts;
  }

  // -----------------------------------------------------------
  // RECEIPT REPRINT FLOW
  // -----------------------------------------------------------
  Future<void> _showReceiptPrintOptions(Map<String, dynamic> payment) async {
    final paymentId = payment['paymentId'] as int?;
    final studentId = payment['studentId'] as int?;

    if (paymentId != null && studentId != null) {
      await NavigationHelper.pushWithSidebar(
        context,
        page: PaymentReceiptScreen(
          paymentId: paymentId,
          studentId: studentId,
          showExportDialog: true,
        ),
        currentUser: _currentUser ?? {},
        pageId: 'bills_payment/payments',
      );
      return;
    }

    if (!mounted) return;
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Re-Print Receipt'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              payment['studentName'] ?? '',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Text('Class: ${payment['className']} - ${payment['armName']}'),
            const SizedBox(height: 8),
            Text('Amount: N ${(payment['amount'] as num).toStringAsFixed(2)}'),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          ElevatedButton.icon(
            onPressed: () {
              Navigator.pop(context);
              _printReceiptThermal(payment);
            },
            icon: const Icon(Icons.bluetooth),
            label: const Text('Bluetooth'),
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.green,
              foregroundColor: Colors.white,
            ),
          ),
          ElevatedButton.icon(
            onPressed: () {
              Navigator.pop(context);
              _printReceiptViaUsb(payment);
            },
            icon: const Icon(Icons.usb),
            label: const Text('USB'),
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.deepPurple,
              foregroundColor: Colors.white,
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _printReceiptThermal(Map<String, dynamic> payment) async {
    if (!ThermalPrinterManager.isConnected) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please connect to a thermal printer first'),
          duration: Duration(seconds: 2),
        ),
      );
      await Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => SidebarScaffold.inherit(context, const ThermalPrinterScreen())),
      );
      if (!ThermalPrinterManager.isConnected) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Printer not connected. Receipt printing cancelled.'),
            backgroundColor: Colors.orange,
          ),
        );
        return;
      }
    }

    try {
      if (!mounted) return;
      showDialog(
        context: context,
        barrierDismissible: false,
        builder: (_) => const Center(child: CircularProgressIndicator()),
      );

      final amount = payment['amount'] as num;
      final schoolName = _school?['name'] ?? "School Name";
      final schoolAddress = _school?['address'] ?? "";
      final studentId = payment['studentId'] as int;

      final term = activeTerm ?? await db.getActiveTerm();
      final session = activeSession ?? (await db.getActiveSession())?['sessionName'];

      final bill = await db.getBillForStudent(studentId, term, session);
      final totalBills = bill != null ? (bill['totalAmount'] as num?)?.toDouble() ?? 0.0 : 0.0;

      final payments = await db.getPayments(studentId, term: term, session: session);
      final totalPaid = payments.fold<double>(
        0.0,
        (sum, p) => sum + ((p['amount'] as num?)?.toDouble() ?? 0.0),
      );

      final outstanding = totalBills - totalPaid;

      await ThermalPrinterManager.printPaymentReceipt(
        schoolName: schoolName,
        schoolAddress: schoolAddress,
        schoolPhone: _school?['phone']?.toString(),
        bankAccounts: _getBankAccounts(),
        studentName: payment['studentName'],
        studentClass: '${payment['className']} - ${payment['armName']}',
        receiptNo: payment['admissionNo'],
        amountPaid: amount.toDouble(),
        paymentDate: payment['paymentDate'],
        paymentMethod: payment['method'],
        paymentFor: payment['paymentFor']?.toString(),
        totalBills: totalBills,
        totalPaid: totalPaid,
        outstanding: outstanding,
      );

      await PrintCounterHelper.incrementReceiptReprintPrinted();

      if (!mounted) return;
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Receipt printed successfully!')),
      );
    } catch (e) {
      if (!mounted) return;
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error printing: $e')),
      );
    }
  }

  Future<void> _printReceiptViaUsb(Map<String, dynamic> payment) async {
    if (!UsbPrinterManager.isConnected) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Connect a USB printer first'), duration: Duration(seconds: 2)),
      );
      await Navigator.push(context, MaterialPageRoute(builder: (_) => SidebarScaffold.inherit(context, const UsbPrinterScreen())));
      if (!UsbPrinterManager.isConnected) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('USB printer not connected. Cancelled.'), backgroundColor: Colors.orange),
        );
        return;
      }
    }
    try {
      if (!mounted) return;
      showDialog(context: context, barrierDismissible: false, builder: (_) => const Center(child: CircularProgressIndicator()));

      final amount = payment['amount'] as num;
      final schoolName = _school?['name'] ?? "School Name";
      final schoolAddress = _school?['address'] ?? "";
      final studentId = payment['studentId'] as int;

      final term = activeTerm ?? await db.getActiveTerm();
      final session = activeSession ?? (await db.getActiveSession())?['sessionName'];
      final bill = await db.getBillForStudent(studentId, term, session);
      final totalBills = bill != null ? (bill['totalAmount'] as num?)?.toDouble() ?? 0.0 : 0.0;
      final payments = await db.getPayments(studentId, term: term, session: session);
      final totalPaid = payments.fold<double>(0.0, (sum, p) => sum + ((p['amount'] as num?)?.toDouble() ?? 0.0));
      final outstanding = totalBills - totalPaid;

      final paperSize = await UsbPrinterManager.getPaperSizeEnum();

      await UsbPrinterManager.printPaymentReceipt(
        schoolName: schoolName,
        schoolAddress: schoolAddress,
        schoolPhone: _school?['phone']?.toString(),
        bankAccounts: _getBankAccounts(),
        studentName: payment['studentName'],
        studentClass: '${payment['className']} - ${payment['armName']}',
        receiptNumber: payment['admissionNo'],
        amountPaid: amount.toDouble(),
        paymentDate: payment['paymentDate'],
        paymentMethod: payment['method'],
        paymentFor: payment['paymentFor']?.toString(),
        term: term,
        totalBill: totalBills,
        outstanding: outstanding,
        paperSize: paperSize,
      );
      await PrintCounterHelper.incrementReceiptReprintPrinted();
      if (!mounted) return;
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Receipt printed via USB!')));
    } catch (e) {
      if (!mounted) return;
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('USB print error: $e'), backgroundColor: Colors.red));
    }
  }

  // -----------------------------------------------------------
  // EXPORT PDF
  // -----------------------------------------------------------
  Future<void> _exportCustomReportPDF() async {
    if (paymentDetails.isEmpty &&
        expenseDetails.isEmpty &&
        stockSummary.isEmpty &&
        salesDetails.isEmpty &&
        salesDebtors.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No data to export for this date range')),
      );
      return;
    }

    await PdfExportHelper.exportPdf(
      context,
      shareSubject: 'Custom Report - $_rangeLabel',
      shareText: 'Custom financial report for $_rangeLabel',
      successMessage: 'Custom report PDF exported successfully!',
      generate: ({required saveToDownloads}) => CustomReportPDFGenerator.generateCustomReportPDF(
        startDate: _startDate,
        endDate: _endDate,
        term: activeTerm,
        session: activeSession,
        schoolProfile: _school ?? {},
        cashTotal: cashTotal,
        posTotal: posTotal,
        transferTotal: transferTotal,
        totalIncome: totalIncome,
        paymentDetails: paymentDetails,
        expenseCashTotal: expenseCashTotal,
        expensePosTotal: expensePosTotal,
        expenseTransferTotal: expenseTransferTotal,
        totalExpenses: totalExpenses,
        expenseDetails: expenseDetails,
        stockSummary: stockSummary,
        salesDetails: salesDetails,
        salesDebtors: salesDebtors,
        salesCashTotal: salesCashTotal,
        salesPosTotal: salesPosTotal,
        salesTransferTotal: salesTransferTotal,
        totalSales: totalSales,
        totalSalesDebt: totalSalesDebt,
        includeIncome: _showIncome,
        includePaymentDetails: _showPayments,
        includeExpenses: _showExpenses,
        includeStockAndSales: _showStockSales,
        reportTabLabel: _tabLabels[_reportTab],
        saveToDownloads: saveToDownloads,
      ),
    );
  }

  // -----------------------------------------------------------
  // UI
  // -----------------------------------------------------------
  //
  // NOTE: this screen uses CustomScrollView + slivers instead of a single
  // SingleChildScrollView(Column(...)). The payments/expenses/sales/stock/
  // debtors lists were previously built with `.map()` spread directly into
  // a Column, which is eager — for a large date range (thousands of
  // records) that built a full Card/ListTile/Table-row widget subtree for
  // every record at once, regardless of what was visible on screen. That
  // was a major memory sink (on top of the app's own data + PDF export),
  // and was the real driver behind out-of-memory crashes on the "Full
  // Report" tab, which shows every one of these lists at once. SliverList
  // (via .builder) only builds the rows actually near the viewport, same as
  // ListView.builder, so viewing a large report no longer holds thousands
  // of widgets in memory simultaneously.
  @override
  Widget build(BuildContext context) => QuickAccessScaffold(
        group: QuickAccessGroup.reports,
        currentId: 'custom',
        child: _buildScreenContent(context),
      );

  Widget _buildScreenContent(BuildContext context) {
    final ds = DisplaySettingsProvider.of(context);
    final filteredPayments = _filteredPayments;
    final paymentCategories = _paymentCategories;

    return Scaffold(
      appBar: AppBar(
        title: Text("Custom Report - $_rangeLabel"),
        backgroundColor: Colors.teal,
      ),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : CustomScrollView(
              physics: const ClampingScrollPhysics(),
              slivers: [
                // ---- Controls, tabs, summary cards, payment section header ----
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(ds.cardPadding, ds.cardPadding, ds.cardPadding, 0),
                  sliver: SliverList.list(
                    children: [
                      // Preset selector row
                      Row(
                        children: [
                          Expanded(child: _presetButton('week', 'This Week', Icons.view_week)),
                          SizedBox(width: ds.cardPadding * 0.5),
                          Expanded(child: _presetButton('month', 'This Month', Icons.calendar_view_month)),
                          SizedBox(width: ds.cardPadding * 0.5),
                          Expanded(child: _presetButton('custom', 'Custom Range', Icons.date_range)),
                        ],
                      ),

                      SizedBox(height: ds.cardPadding * 0.75),

                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 14),
                        decoration: BoxDecoration(
                          color: Colors.teal.shade50,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.teal.shade200),
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.event_note, color: Colors.teal.shade700, size: 18),
                            const SizedBox(width: 8),
                            Text(
                              'Period: $_rangeLabel',
                              style: TextStyle(
                                fontSize: ds.bodyFontSize * 0.9,
                                fontWeight: FontWeight.w600,
                                color: Colors.teal.shade800,
                              ),
                            ),
                          ],
                        ),
                      ),

                      SizedBox(height: ds.cardPadding * 0.75),

                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton.icon(
                          onPressed: paymentDetails.isNotEmpty ||
                                     expenseDetails.isNotEmpty ||
                                     stockSummary.isNotEmpty ||
                                     salesDetails.isNotEmpty ||
                                     salesDebtors.isNotEmpty
                              ? _exportCustomReportPDF
                              : null,
                          icon: Icon(Icons.picture_as_pdf, size: ds.iconSize),
                          label: Text(
                            'Export PDF',
                            style: TextStyle(fontSize: ds.bodyFontSize, fontWeight: FontWeight.bold),
                          ),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.red.shade700,
                            foregroundColor: Colors.white,
                            padding: EdgeInsets.symmetric(vertical: ds.cardPadding),
                            elevation: 3,
                          ),
                        ),
                      ),

                      SizedBox(height: ds.cardPadding * 0.75),

                      // REPORT VIEW TABS
                      Container(
                        decoration: BoxDecoration(
                          color: Colors.teal.shade50,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: Colors.teal.shade200),
                        ),
                        child: TabBar(
                          controller: _tabController,
                          isScrollable: true,
                          tabAlignment: TabAlignment.start,
                          indicatorColor: Colors.teal.shade700,
                          indicatorSize: TabBarIndicatorSize.tab,
                          labelColor: Colors.white,
                          unselectedLabelColor: Colors.teal.shade700,
                          labelStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                          unselectedLabelStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
                          indicator: BoxDecoration(
                            color: Colors.teal.shade700,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          tabs: _tabLabels.map((label) => Tab(text: label)).toList(),
                        ),
                      ),

                      SizedBox(height: ds.cardPadding * 1.25),

                      // INCOME SUMMARY
                      if (_showIncome) ...[
                        Card(
                          elevation: 4,
                          color: Colors.green.shade50,
                          child: Padding(
                            padding: const EdgeInsets.all(18),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Icon(Icons.attach_money, color: Colors.green.shade700, size: 28),
                                    const SizedBox(width: 8),
                                    const Text(
                                      'INCOME SUMMARY (SCHOOL FEES & OFFICE SALES)',
                                      style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                                    ),
                                  ],
                                ),
                                const Divider(height: 20),
                                _row("Cash Received (School Fees)", "N ${NumberFormat('#,##0.00').format(cashTotal)}"),
                                const SizedBox(height: 5),
                                _row("Cash Received (Office Sales)", "N ${NumberFormat('#,##0.00').format(salesCashTotal)}"),
                                const SizedBox(height: 10),
                                _row("POS Received (School Fees)", "N ${NumberFormat('#,##0.00').format(posTotal)}"),
                                const SizedBox(height: 5),
                                _row("POS Received (Office Sales)", "N ${NumberFormat('#,##0.00').format(salesPosTotal)}"),
                                const SizedBox(height: 10),
                                _row("Transfer Received (School Fees)", "N ${NumberFormat('#,##0.00').format(transferTotal)}"),
                                const SizedBox(height: 5),
                                _row("Transfer Received (Office Sales)", "N ${NumberFormat('#,##0.00').format(salesTransferTotal)}"),
                                const Divider(height: 25),
                                _row(
                                  "TOTAL INCOME",
                                  "N ${NumberFormat('#,##0.00').format(totalIncome + totalSales)}",
                                  bold: true,
                                  color: Colors.green.shade800,
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 20),
                      ],

                      // EXPENSES SUMMARY
                      if (_showExpenses) ...[
                        Card(
                          elevation: 4,
                          color: Colors.orange.shade50,
                          child: Padding(
                            padding: const EdgeInsets.all(18),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Icon(Icons.receipt_long, color: Colors.orange.shade800, size: 28),
                                    const SizedBox(width: 8),
                                    const Text(
                                      'EXPENSES SUMMARY',
                                      style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                                    ),
                                  ],
                                ),
                                const Divider(height: 20),
                                _row("Cash Paid", "N ${NumberFormat('#,##0.00').format(expenseCashTotal)}"),
                                const SizedBox(height: 10),
                                _row("POS Paid", "N ${NumberFormat('#,##0.00').format(expensePosTotal)}"),
                                const SizedBox(height: 10),
                                _row("Transfers Paid", "N ${NumberFormat('#,##0.00').format(expenseTransferTotal)}"),
                                const Divider(height: 25),
                                _row(
                                  "TOTAL EXPENSES",
                                  "N ${NumberFormat('#,##0.00').format(totalExpenses)}",
                                  bold: true,
                                  color: Colors.red.shade800,
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 20),
                      ],

                      // NET INCOME
                      if (_showIncome && _showExpenses) Card(
                        elevation: 5,
                        color: Colors.blue.shade50,
                        child: Padding(
                          padding: const EdgeInsets.all(20),
                          child: Builder(
                            builder: (context) {
                              final netCash = (cashTotal + salesCashTotal) - expenseCashTotal;
                              final netPos = (posTotal + salesPosTotal) - expensePosTotal;
                              final netTransfer = (transferTotal + salesTransferTotal) - expenseTransferTotal;
                              final netIncome = (totalIncome + totalSales) - totalExpenses;

                              return Column(
                                children: [
                                  Row(
                                    children: [
                                      Icon(
                                        netIncome >= 0 ? Icons.trending_up : Icons.trending_down,
                                        color: netIncome >= 0 ? Colors.green.shade700 : Colors.red.shade700,
                                        size: 28,
                                      ),
                                      const SizedBox(width: 8),
                                      const Expanded(
                                        child: Text(
                                          'NET INCOME',
                                          style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const Divider(height: 20),
                                  Container(
                                    padding: const EdgeInsets.all(12),
                                    decoration: BoxDecoration(
                                      color: Colors.white,
                                      borderRadius: BorderRadius.circular(8),
                                      border: Border.all(color: Colors.blue.shade200),
                                    ),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'Breakdown',
                                          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: Colors.blue.shade700),
                                        ),
                                        const SizedBox(height: 10),
                                        _netBreakdownRow('Total Cash at Hand', '(Cash Income - Cash Expenses)', netCash),
                                        const SizedBox(height: 10),
                                        _netBreakdownRow('Total POS', '(POS Income - POS Expenses)', netPos),
                                        const SizedBox(height: 10),
                                        _netBreakdownRow('Total Transfer', '(Transfer Income - Transfer Expenses)', netTransfer),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(height: 15),
                                  const Divider(height: 1),
                                  const SizedBox(height: 15),
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    children: [
                                      const Text('NET INCOME', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                                      Text(
                                        'N ${NumberFormat('#,##0.00').format(netIncome)}',
                                        style: TextStyle(
                                          fontSize: 20,
                                          fontWeight: FontWeight.bold,
                                          color: netIncome >= 0 ? Colors.green.shade800 : Colors.red.shade800,
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              );
                            },
                          ),
                        ),
                      ),

                      if (_showPayments) ...[
                        const SizedBox(height: 30),

                        // SCHOOL FEES PAYMENT DETAILS Section Header
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: Colors.green.shade700,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.people, color: Colors.white, size: 24),
                              const SizedBox(width: 8),
                              Text(
                                "SCHOOL FEES PAYMENT DETAILS (${paymentDetails.length})",
                                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white),
                              ),
                            ],
                          ),
                        ),

                        const SizedBox(height: 10),

                        if (paymentDetails.isEmpty)
                          Center(
                            child: Padding(
                              padding: const EdgeInsets.all(32),
                              child: Column(
                                children: [
                                  Icon(Icons.receipt_long, size: 64, color: Colors.grey.shade400),
                                  const SizedBox(height: 16),
                                  Text(
                                    "No payments recorded for this period",
                                    style: TextStyle(fontSize: 16, color: Colors.grey.shade600),
                                  ),
                                ],
                              ),
                            ),
                          )
                        else ...[
                          SizedBox(
                            height: 40,
                            child: ListView.separated(
                              scrollDirection: Axis.horizontal,
                              itemCount: paymentCategories.length,
                              separatorBuilder: (_, _) => const SizedBox(width: 8),
                              itemBuilder: (_, i) {
                                final label = paymentCategories[i];
                                final count = i == 0
                                    ? paymentDetails.length
                                    : paymentDetails
                                        .where((p) => (p['paymentFor'] ?? 'School Fees') == label)
                                        .length;
                                final selected = _paymentTabIndex == i;
                                return GestureDetector(
                                  onTap: () => setState(() => _paymentTabIndex = i),
                                  child: AnimatedContainer(
                                    duration: const Duration(milliseconds: 200),
                                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                                    decoration: BoxDecoration(
                                      color: selected ? Colors.green.shade700 : Colors.grey.shade100,
                                      borderRadius: BorderRadius.circular(20),
                                      border: Border.all(
                                        color: selected ? Colors.green.shade700 : Colors.grey.shade300,
                                      ),
                                    ),
                                    child: Text(
                                      '$label ($count)',
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                        color: selected ? Colors.white : Colors.grey.shade700,
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),

                          const SizedBox(height: 10),

                          // Payment method filter tabs (All, Cash, Transfer, POS)
                          SizedBox(
                            height: 40,
                            child: ListView.separated(
                              scrollDirection: Axis.horizontal,
                              itemCount: _methodCategories.length,
                              separatorBuilder: (_, _) => const SizedBox(width: 8),
                              itemBuilder: (_, i) {
                                final label = _methodCategories[i];
                                final selected = _methodTabIndex == i;
                                return GestureDetector(
                                  onTap: () => setState(() => _methodTabIndex = i),
                                  child: AnimatedContainer(
                                    duration: const Duration(milliseconds: 200),
                                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                                    decoration: BoxDecoration(
                                      color: selected ? Colors.indigo.shade700 : Colors.grey.shade100,
                                      borderRadius: BorderRadius.circular(20),
                                      border: Border.all(
                                        color: selected ? Colors.indigo.shade700 : Colors.grey.shade300,
                                      ),
                                    ),
                                    child: Text(
                                      label,
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                        color: selected ? Colors.white : Colors.grey.shade700,
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),

                          const SizedBox(height: 10),
                        ],
                      ],
                    ],
                  ),
                ),

                // ---- Payment cards (lazy) ----
                if (_showPayments && filteredPayments.isNotEmpty)
                  SliverPadding(
                    padding: EdgeInsets.symmetric(horizontal: ds.cardPadding),
                    sliver: SliverList.builder(
                      itemCount: filteredPayments.length,
                      itemBuilder: (context, index) =>
                          _buildPaymentListItem(filteredPayments[index], index),
                    ),
                  ),

                // ---- Payment method breakdown footer ----
                if (_showPayments && filteredPayments.isNotEmpty)
                  SliverPadding(
                    padding: EdgeInsets.symmetric(horizontal: ds.cardPadding),
                    sliver: SliverToBoxAdapter(
                      child: _buildTabPaymentBreakdown(filteredPayments),
                    ),
                  ),

                // ---- SALES SUMMARY (lazy rows) ----
                if (_showStockSales && salesDetails.isNotEmpty)
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(ds.cardPadding, 30, ds.cardPadding, 0),
                    sliver: DecoratedSliver(
                      decoration: BoxDecoration(
                        color: Colors.teal.shade50,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      sliver: SliverPadding(
                        padding: const EdgeInsets.all(18),
                        sliver: SliverMainAxisGroup(
                          slivers: [
                            SliverToBoxAdapter(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Icon(Icons.shopping_cart, color: Colors.teal.shade700, size: 24),
                                      const SizedBox(width: 8),
                                      const Text('SALES SUMMARY', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                                    ],
                                  ),
                                  const Divider(height: 20),
                                  const SizedBox(height: 10),
                                  _flexTableRow(
                                    values: const ['S/N', 'Item(s) Sold', 'Qty', 'Payment Status', 'Amount Paid', 'Buyer Details'],
                                    flexes: const [2, 6, 3, 4, 4, 5],
                                    isHeader: true,
                                    backgroundColor: Colors.teal.shade200,
                                    borderColor: Colors.teal.shade300,
                                  ),
                                ],
                              ),
                            ),
                            SliverList.builder(
                              itemCount: salesDetails.length,
                              itemBuilder: (context, index) => _buildSalesSummaryRow(salesDetails[index], index),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),

                // ---- EXPENSES DETAILS header + empty state ----
                if (_showExpenses)
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(ds.cardPadding, 30, ds.cardPadding, 0),
                    sliver: SliverToBoxAdapter(
                      child: Column(
                        children: [
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: Colors.orange.shade700,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Row(
                              children: [
                                const Icon(Icons.receipt, color: Colors.white, size: 24),
                                const SizedBox(width: 8),
                                Text(
                                  "EXPENSES DETAILS (${expenseDetails.length})",
                                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 10),
                          if (expenseDetails.isEmpty)
                            Center(
                              child: Padding(
                                padding: const EdgeInsets.all(24),
                                child: Column(
                                  children: [
                                    Icon(Icons.check_circle, size: 48, color: Colors.green.shade400),
                                    const SizedBox(height: 8),
                                    Text(
                                      "No expenses recorded for this period",
                                      style: TextStyle(fontSize: 14, color: Colors.grey.shade600),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),

                // ---- Expense cards (lazy) ----
                if (_showExpenses && expenseDetails.isNotEmpty)
                  SliverPadding(
                    padding: EdgeInsets.symmetric(horizontal: ds.cardPadding),
                    sliver: SliverList.builder(
                      itemCount: expenseDetails.length,
                      itemBuilder: (context, index) =>
                          _buildExpenseListItem(expenseDetails[index], index),
                    ),
                  ),

                // ---- STOCK & SALES REPORT section header ----
                if (_showStockSales)
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(ds.cardPadding, 40, ds.cardPadding, 0),
                    sliver: SliverToBoxAdapter(
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: [Colors.brown.shade700, Colors.brown.shade500],
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                          ),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.inventory_2, color: Colors.white, size: 24),
                            const SizedBox(width: 8),
                            const Text(
                              "STOCK & SALES REPORT",
                              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),

                // ---- STOCK SUMMARY (lazy rows) ----
                if (_showStockSales && stockSummary.isNotEmpty)
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(ds.cardPadding, 20, ds.cardPadding, 0),
                    sliver: DecoratedSliver(
                      decoration: BoxDecoration(
                        color: Colors.brown.shade50,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      sliver: SliverPadding(
                        padding: const EdgeInsets.all(18),
                        sliver: SliverMainAxisGroup(
                          slivers: [
                            SliverToBoxAdapter(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Icon(Icons.inventory, color: Colors.brown.shade700, size: 24),
                                      const SizedBox(width: 8),
                                      const Text('STOCK SUMMARY', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                                    ],
                                  ),
                                  const Divider(height: 20),
                                  const SizedBox(height: 10),
                                  _flexTableRow(
                                    values: const ['S/N', 'Item Name', 'Total in Stock', 'Qty Sold', 'Qty Remain'],
                                    flexes: const [1, 3, 2, 2, 2],
                                    isHeader: true,
                                    backgroundColor: Colors.brown.shade200,
                                    borderColor: Colors.brown.shade300,
                                  ),
                                ],
                              ),
                            ),
                            SliverList.builder(
                              itemCount: stockSummary.length,
                              itemBuilder: (context, index) => _buildStockSummaryRow(stockSummary[index], index),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),

                // ---- SALES DEBTORS (lazy rows) ----
                if (_showStockSales && salesDebtors.isNotEmpty)
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(ds.cardPadding, 20, ds.cardPadding, 0),
                    sliver: DecoratedSliver(
                      decoration: BoxDecoration(
                        color: Colors.red.shade50,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      sliver: SliverPadding(
                        padding: const EdgeInsets.all(18),
                        sliver: SliverMainAxisGroup(
                          slivers: [
                            SliverToBoxAdapter(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Icon(Icons.account_balance_wallet, color: Colors.red.shade700, size: 24),
                                      const SizedBox(width: 8),
                                      const Text('SALES DEBTORS', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                                    ],
                                  ),
                                  const Divider(height: 20),
                                  const SizedBox(height: 10),
                                  _flexTableRow(
                                    values: const ['S/N', 'Name of Debtor', 'Item(s) Purchased', 'Total Amount', 'Total Paid', 'Outstanding'],
                                    flexes: const [2, 5, 6, 4, 4, 4],
                                    isHeader: true,
                                    backgroundColor: Colors.red.shade200,
                                    borderColor: Colors.red.shade300,
                                  ),
                                ],
                              ),
                            ),
                            SliverList.builder(
                              itemCount: salesDebtors.length,
                              itemBuilder: (context, index) => _buildSalesDebtorRow(salesDebtors[index], index),
                            ),
                            SliverToBoxAdapter(
                              child: Padding(
                                padding: const EdgeInsets.only(top: 15),
                                child: Column(
                                  children: [
                                    const Divider(height: 25),
                                    _row(
                                      "TOTAL SALES DEBT",
                                      "N ${NumberFormat('#,##0.00').format(totalSalesDebt)}",
                                      bold: true,
                                      color: Colors.red.shade800,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),

                // ---- Empty state + bottom padding ----
                if (_showStockSales)
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(ds.cardPadding, 20, ds.cardPadding, ds.cardPadding),
                    sliver: SliverToBoxAdapter(
                      child: (stockSummary.isEmpty && salesDetails.isEmpty && salesDebtors.isEmpty)
                          ? Center(
                              child: Padding(
                                padding: const EdgeInsets.all(32),
                                child: Column(
                                  children: [
                                    Icon(Icons.inventory_2, size: 64, color: Colors.grey.shade400),
                                    const SizedBox(height: 16),
                                    Text(
                                      "No stock or sales data for this period",
                                      style: TextStyle(fontSize: 16, color: Colors.grey.shade600),
                                    ),
                                  ],
                                ),
                              ),
                            )
                          : const SizedBox.shrink(),
                    ),
                  )
                else
                  SliverPadding(padding: EdgeInsets.only(bottom: ds.cardPadding)),
              ],
            ),
    );
  }

  Widget _presetButton(String preset, String label, IconData icon) {
    final selected = _activePreset == preset;
    return ElevatedButton.icon(
      onPressed: () => _applyPreset(preset),
      icon: Icon(icon, size: 18),
      label: Text(label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
      style: ElevatedButton.styleFrom(
        backgroundColor: selected ? Colors.teal : Colors.grey.shade200,
        foregroundColor: selected ? Colors.white : Colors.grey.shade800,
        padding: const EdgeInsets.symmetric(vertical: 12),
        elevation: selected ? 3 : 0,
      ),
    );
  }

  Widget _netBreakdownRow(String label, String sublabel, double amount) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500)),
            Text(sublabel, style: TextStyle(fontSize: 11, color: Colors.grey.shade600)),
          ],
        ),
        Text(
          'N ${NumberFormat('#,##0.00').format(amount)}',
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.bold,
            color: amount >= 0 ? Colors.green.shade700 : Colors.red.shade700,
          ),
        ),
      ],
    );
  }

  Widget _buildTabPaymentBreakdown(List<Map<String, dynamic>> payments) {
    double cash = 0, pos = 0, transfer = 0;
    for (final p in payments) {
      final amount = (p['amount'] as num).toDouble();
      final method = (p['method'] as String).toUpperCase();
      if (method == 'CASH') {
        cash += amount;
      } else if (method == 'POS') {
        pos += amount;
      } else {
        transfer += amount;
      }
    }
    final total = cash + pos + transfer;

    return Container(
      margin: const EdgeInsets.only(top: 12),
      decoration: BoxDecoration(
        color: Colors.green.shade50,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.green.shade200),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: Colors.green.shade700,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(9)),
            ),
            child: const Text(
              'PAYMENT METHOD BREAKDOWN',
              style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold, letterSpacing: 0.5),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                _breakdownChip(Icons.money, 'Cash', cash, Colors.green.shade700),
                const SizedBox(width: 8),
                _breakdownChip(Icons.swap_horiz, 'Transfer', transfer, Colors.orange.shade700),
                const SizedBox(width: 8),
                _breakdownChip(Icons.credit_card, 'POS', pos, Colors.blue.shade700),
                const Spacer(),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    const Text('TOTAL', style: TextStyle(fontSize: 11, color: Colors.grey)),
                    Text(
                      'N ${NumberFormat('#,##0.00').format(total)}',
                      style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: Colors.green.shade800),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _breakdownChip(IconData icon, String label, double amount, Color color) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, size: 14, color: color),
            const SizedBox(width: 4),
            Text(label, style: TextStyle(fontSize: 11, color: color, fontWeight: FontWeight.w600)),
          ],
        ),
        const SizedBox(height: 2),
        Text(
          'N ${NumberFormat('#,##0.00').format(amount)}',
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
        ),
      ],
    );
  }

  Widget _tableCell(String text, {bool isHeader = false, TextAlign align = TextAlign.left}) {
    return Padding(
      padding: const EdgeInsets.all(4.0),
      child: Text(
        text,
        textAlign: align,
        style: TextStyle(
          fontSize: isHeader ? 13.0 : 12.0,
          fontWeight: isHeader ? FontWeight.bold : FontWeight.normal,
          color: isHeader ? Colors.black87 : Colors.black,
        ),
      ),
    );
  }

  Widget _row(String label, String value, {bool bold = false, Color color = Colors.black}) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label, style: TextStyle(fontSize: 16, fontWeight: bold ? FontWeight.bold : FontWeight.w500)),
        Text(
          value,
          style: TextStyle(fontSize: 17, fontWeight: bold ? FontWeight.bold : FontWeight.normal, color: color),
        ),
      ],
    );
  }

  // -----------------------------------------------------------
  // LAZY LIST ROW BUILDERS
  // -----------------------------------------------------------
  // Table-style row built from Row + Expanded instead of the Table widget,
  // so it can be used inside a SliverList (Table requires all rows to be
  // built eagerly up front, which is exactly what we're avoiding here).
  Widget _flexTableRow({
    required List<String> values,
    required List<int> flexes,
    List<TextAlign>? aligns,
    bool isHeader = false,
    Color? backgroundColor,
    required Color borderColor,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (int i = 0; i < values.length; i++)
          Expanded(
            flex: flexes[i],
            child: Container(
              decoration: BoxDecoration(
                color: backgroundColor,
                border: Border.all(color: borderColor, width: 0.5),
              ),
              child: _tableCell(
                values[i],
                isHeader: isHeader,
                align: aligns != null ? aligns[i] : TextAlign.left,
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildPaymentListItem(Map<String, dynamic> payment, int index) {
    final amount = payment['amount'] as num;
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: payment['method'] == 'CASH'
              ? Colors.green
              : payment['method'] == 'POS'
                  ? Colors.blue
                  : Colors.orange,
          child: Text(
            '${index + 1}',
            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
          ),
        ),
        title: Text(
          payment['studentName'],
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${payment['className']} - ${payment['armName']}'),
            Row(
              children: [
                Container(
                  margin: const EdgeInsets.only(top: 3, right: 6),
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: Colors.green.shade50,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.green.shade200),
                  ),
                  child: Text(
                    payment['paymentFor'] ?? 'School Fees',
                    style: TextStyle(fontSize: 11, color: Colors.green.shade700),
                  ),
                ),
                Text(
                  '${payment['method']} • N ${NumberFormat('#,##0.00').format(amount)}',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: Colors.grey.shade700),
                ),
              ],
            ),
          ],
        ),
        trailing: IconButton(
          icon: const Icon(Icons.print),
          tooltip: 'Re-print Receipt',
          onPressed: () => _showReceiptPrintOptions(payment),
        ),
        isThreeLine: true,
      ),
    );
  }

  Widget _buildExpenseListItem(Map<String, dynamic> expense, int index) {
    final amount = expense['amount'] as num;
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: expense['method'] == 'CASH'
              ? Colors.red.shade300
              : expense['method'] == 'POS'
                  ? Colors.orange.shade300
                  : Colors.brown.shade300,
          child: Text(
            '${index + 1}',
            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
          ),
        ),
        title: Text(
          expense['description'],
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${expense['category']} • ${expense['recipient']}'),
            Text(
              '${expense['method']} • N ${NumberFormat('#,##0.00').format(amount)}',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: Colors.red.shade700),
            ),
          ],
        ),
        isThreeLine: true,
      ),
    );
  }

  Widget _buildSalesSummaryRow(Map<String, dynamic> sale, int index) {
    final items = sale['items'] as List<Map<String, dynamic>>;
    final itemsText = items.map((item) {
      final isCustom = item['isCustomItem'] == true;
      return isCustom
          ? '${item['itemName']} [Custom] (x${item['quantity']})'
          : '${item['itemName']} (x${item['quantity']})';
    }).join(', ');
    final totalPaid = (sale['totalPaid'] as num).toDouble();
    final totalAmount = (sale['totalAmount'] as num).toDouble();
    final outstanding = totalAmount - totalPaid;

    String paymentStatus;
    if (outstanding <= 0) {
      paymentStatus = 'Paid';
    } else if (totalPaid > 0) {
      paymentStatus = 'Part Payment';
    } else {
      paymentStatus = 'Unpaid';
    }

    return _flexTableRow(
      values: [
        '${index + 1}',
        itemsText,
        '${sale['totalQtySold']}',
        paymentStatus,
        'N ${NumberFormat('#,##0.00').format(totalPaid)}',
        '${sale['buyerName']} (${sale['buyerType']})',
      ],
      flexes: const [2, 6, 3, 4, 4, 5],
      aligns: const [
        TextAlign.left,
        TextAlign.left,
        TextAlign.center,
        TextAlign.center,
        TextAlign.right,
        TextAlign.left,
      ],
      backgroundColor: Colors.teal.shade50,
      borderColor: Colors.teal.shade300,
    );
  }

  Widget _buildStockSummaryRow(Map<String, dynamic> item, int index) {
    return _flexTableRow(
      values: [
        '${index + 1}',
        item['itemName'].toString(),
        '${item['beginningQuantity']}',
        '${item['qtySold']}',
        '${item['remainingQuantity']}',
      ],
      flexes: const [1, 3, 2, 2, 2],
      aligns: const [
        TextAlign.left,
        TextAlign.left,
        TextAlign.center,
        TextAlign.center,
        TextAlign.center,
      ],
      backgroundColor: Colors.brown.shade50,
      borderColor: Colors.brown.shade300,
    );
  }

  Widget _buildSalesDebtorRow(Map<String, dynamic> debtor, int index) {
    return _flexTableRow(
      values: [
        '${index + 1}',
        '${debtor['buyerName']} (${debtor['buyerType']})',
        debtor['itemsPurchased'].toString(),
        'N ${NumberFormat('#,##0.00').format(debtor['totalAmount'])}',
        'N ${NumberFormat('#,##0.00').format(debtor['totalPaid'])}',
        'N ${NumberFormat('#,##0.00').format(debtor['outstandingBalance'])}',
      ],
      flexes: const [2, 5, 6, 4, 4, 4],
      aligns: const [
        TextAlign.left,
        TextAlign.left,
        TextAlign.left,
        TextAlign.right,
        TextAlign.right,
        TextAlign.right,
      ],
      backgroundColor: Colors.red.shade50,
      borderColor: Colors.red.shade300,
    );
  }
}
