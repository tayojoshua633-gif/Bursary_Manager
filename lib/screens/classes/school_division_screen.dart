// lib/screens/classes/school_division_screen.dart
// School divisions (Pre-Primary, Primary, JSS, SSS...) and which classes
// belong to each. Ported from DSM (School Management > School Divisions).
import 'package:flutter/material.dart';
import '../../data/database_helper_wrapper.dart';
import '../../utils/school_sync_registry.dart';

class SchoolDivisionScreen extends StatefulWidget {
  const SchoolDivisionScreen({super.key});

  @override
  State<SchoolDivisionScreen> createState() => _SchoolDivisionScreenState();
}

class _SchoolDivisionScreenState extends State<SchoolDivisionScreen> {
  final _dbHelper = DatabaseHelperWrapper();
  List<Map<String, dynamic>> _divisions = [];
  List<Map<String, dynamic>> _classes = [];
  bool _isLoading = true;
  // Linked schools on Read-Only devices can view divisions but not edit them.
  bool _readOnly = false;

  @override
  void initState() {
    super.initState();
    SchoolSyncRegistry.isReadOnlyMode().then((ro) {
      if (mounted) setState(() => _readOnly = ro);
    });
    _loadData();
  }

  void _showError(Object e) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Error: $e'), backgroundColor: Colors.red),
    );
  }

  void _showSuccess(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), backgroundColor: Colors.green),
    );
  }

  Future<void> _loadData() async {
    setState(() => _isLoading = true);
    try {
      final divisions = await _dbHelper.getAllSchoolDivisions();
      final classes = await _dbHelper.getClasses();
      if (!mounted) return;
      setState(() {
        _divisions = divisions;
        _classes = classes;
        _isLoading = false;
      });
    } catch (e) {
      if (mounted) setState(() => _isLoading = false);
      _showError(e);
    }
  }

  Future<void> _showDivisionDialog({Map<String, dynamic>? division}) async {
    final nameCtrl = TextEditingController(text: division?['name'] ?? '');
    final descCtrl = TextEditingController(text: division?['description'] ?? '');
    final formKey = GlobalKey<FormState>();

    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(division == null ? 'Add Division' : 'Edit Division'),
        content: Form(
          key: formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: nameCtrl,
                decoration: const InputDecoration(
                  labelText: 'Division Name *',
                  hintText: 'e.g. Junior Section, Senior Section',
                  border: OutlineInputBorder(),
                ),
                validator: (v) => v == null || v.trim().isEmpty ? 'Required' : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: descCtrl,
                decoration: const InputDecoration(
                  labelText: 'Description',
                  border: OutlineInputBorder(),
                ),
                maxLines: 2,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () {
              if (formKey.currentState!.validate()) Navigator.pop(ctx, true);
            },
            child: Text(division == null ? 'Add' : 'Save'),
          ),
        ],
      ),
    );

    if (result != true) return;
    try {
      final data = {
        'name': nameCtrl.text.trim(),
        'description': descCtrl.text.trim(),
      };
      if (division == null) {
        await _dbHelper.insertSchoolDivision(data);
      } else {
        await _dbHelper.updateSchoolDivision(division['id'] as int, data);
      }
      _loadData();
    } catch (e) {
      _showError(e);
    }
  }

  Future<void> _deleteDivision(Map<String, dynamic> division) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Division'),
        content: Text('Delete "${division['name']}"? This will also remove its class allocations.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red, foregroundColor: Colors.white),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    try {
      await _dbHelper.deleteSchoolDivision(division['id'] as int);
      _loadData();
      _showSuccess('Division deleted');
    } catch (e) {
      _showError(e);
    }
  }

  Future<void> _restoreDefaults() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Restore Default Divisions'),
        content: const Text(
          'This will restore the default school divisions (Pre-Primary, Primary, Junior Secondary, Senior Secondary). '
          'Existing custom divisions will be kept.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Restore'),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    try {
      await _dbHelper.restoreDefaultDivisions();
      _loadData();
      _showSuccess('Default divisions restored');
    } catch (e) {
      _showError(e);
    }
  }

  Future<void> _showAllocateClassesDialog(Map<String, dynamic> division) async {
    final divisionId = division['id'] as int;
    final List<Map<String, dynamic>> allocated;
    try {
      allocated = await _dbHelper.getClassesByDivision(divisionId);
    } catch (e) {
      _showError(e);
      return;
    }
    final selectedIds = allocated.map((c) => c['classId'] as int).toSet();

    if (!mounted) return;

    final save = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text('Allocate Classes to "${division['name']}"'),
          content: SizedBox(
            width: 400,
            child: _classes.isEmpty
                ? const Text('No classes available. Create classes first.')
                : ListView.builder(
                    shrinkWrap: true,
                    itemCount: _classes.length,
                    itemBuilder: (ctx, i) {
                      final cls = _classes[i];
                      final classId = cls['id'] as int;
                      return CheckboxListTile(
                        title: Text(cls['name'] ?? 'Class $classId'),
                        value: selectedIds.contains(classId),
                        onChanged: (checked) {
                          setDialogState(() {
                            if (checked == true) {
                              selectedIds.add(classId);
                            } else {
                              selectedIds.remove(classId);
                            }
                          });
                        },
                      );
                    },
                  ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save')),
          ],
        ),
      ),
    );
    if (save != true) return;
    try {
      await _dbHelper.setDivisionClasses(divisionId, selectedIds.toList());
      _loadData();
      _showSuccess('Classes allocated');
    } catch (e) {
      _showError(e);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('School Divisions'),
        backgroundColor: Colors.deepPurple,
        foregroundColor: Colors.white,
        actions: [
          if (!_readOnly)
            TextButton.icon(
              onPressed: _restoreDefaults,
              icon: const Icon(Icons.restore, color: Colors.white),
              label: const Text('Restore Defaults', style: TextStyle(color: Colors.white)),
            ),
        ],
      ),
      floatingActionButton: _readOnly
          ? null
          : FloatingActionButton(
              onPressed: () => _showDivisionDialog(),
              backgroundColor: Colors.deepPurple,
              child: const Icon(Icons.add, color: Colors.white),
            ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _divisions.isEmpty
              ? Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.account_tree_outlined, size: 64, color: Colors.grey[400]),
                      const SizedBox(height: 16),
                      Text('No divisions yet', style: TextStyle(fontSize: 18, color: Colors.grey[600])),
                      const SizedBox(height: 8),
                      Text(_readOnly
                          ? 'This school has no divisions set up'
                          : 'Tap + to add a division, or use Restore Defaults'),
                    ],
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(16),
                  itemCount: _divisions.length,
                  itemBuilder: (ctx, i) {
                    final div = _divisions[i];
                    return Card(
                      margin: const EdgeInsets.only(bottom: 12),
                      child: ExpansionTile(
                        leading: CircleAvatar(
                          backgroundColor: Colors.deepPurple.withValues(alpha: 0.1),
                          child: const Icon(Icons.account_tree, color: Colors.deepPurple),
                        ),
                        title: Text(div['name'] ?? '', style: const TextStyle(fontWeight: FontWeight.bold)),
                        subtitle: Text(div['description'] ?? '', maxLines: 1, overflow: TextOverflow.ellipsis),
                        trailing: _readOnly
                            ? null
                            : Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    icon: const Icon(Icons.class_outlined, color: Colors.blue),
                                    tooltip: 'Allocate Classes',
                                    onPressed: () => _showAllocateClassesDialog(div),
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.edit, color: Colors.orange),
                                    tooltip: 'Edit',
                                    onPressed: () => _showDivisionDialog(division: div),
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.delete, color: Colors.red),
                                    tooltip: 'Delete',
                                    onPressed: () => _deleteDivision(div),
                                  ),
                                ],
                              ),
                        children: [
                          FutureBuilder<List<Map<String, dynamic>>>(
                            future: _dbHelper.getClassesByDivision(div['id'] as int),
                            builder: (ctx, snap) {
                              if (snap.connectionState == ConnectionState.waiting) {
                                return const Padding(
                                  padding: EdgeInsets.all(16),
                                  child: CircularProgressIndicator(),
                                );
                              }
                              final classes = snap.data ?? [];
                              if (classes.isEmpty) {
                                return const Padding(
                                  padding: EdgeInsets.all(16),
                                  child: Text('No classes allocated', style: TextStyle(color: Colors.grey)),
                                );
                              }
                              return Padding(
                                padding: const EdgeInsets.all(12),
                                child: Wrap(
                                  spacing: 8,
                                  runSpacing: 4,
                                  children: classes
                                      .map((c) => Chip(
                                            label: Text(c['className'] ?? 'Class'),
                                            backgroundColor: Colors.deepPurple.withValues(alpha: 0.1),
                                          ))
                                      .toList(),
                                ),
                              );
                            },
                          ),
                        ],
                      ),
                    );
                  },
                ),
    );
  }
}
