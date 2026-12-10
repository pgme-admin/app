import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:pgme/core/models/profile_field_rules.dart';
import 'package:pgme/core/models/user_model.dart';
import 'package:pgme/core/services/profile_fields_service.dart';
import 'package:pgme/core/providers/theme_provider.dart';
import 'package:pgme/core/services/user_service.dart';
import 'package:pgme/core/theme/app_theme.dart';
import 'package:pgme/core/utils/responsive_helper.dart';
import 'package:pgme/core/widgets/app_dialog.dart';
import 'package:pgme/features/auth/providers/auth_provider.dart';
import 'package:pgme/core/widgets/tappable.dart';

/// Edit profile. Phone number, student ID and email are shown but cannot be
/// changed; the other details follow the server's rules (admin: Settings >
/// Student Profile Fields): a detail that is not asked is hidden, a required
/// one cannot be emptied. Without the rules every detail shows, as before.
class EditProfileScreen extends StatefulWidget {
  final UserModel user;

  /// Where the rules come from (tests); the server by default.
  final Future<ProfileFieldRules> Function()? loadRules;

  const EditProfileScreen({super.key, required this.user, this.loadRules});

  @override
  State<EditProfileScreen> createState() => _EditProfileScreenState();
}

class _EditProfileScreenState extends State<EditProfileScreen> {
  final _formKey = GlobalKey<FormState>();
  final UserService _userService = UserService();

  late TextEditingController _nameController;
  late TextEditingController _addressController;
  late TextEditingController _organisationController;
  late TextEditingController _designationController;
  late TextEditingController _ugCollegeController;
  late TextEditingController _pgCollegeController;

  String? _selectedGender;
  DateTime? _originalDob;
  DateTime? _selectedDob;
  bool _isLoading = false;
  String? _error;

  /// Null until the rules arrive (the details wait for them, so nothing jumps).
  ProfileFieldRules? _rules;

  final List<String> _genderOptions = ['Male', 'Female', 'Other'];

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.user.name);
    _addressController = TextEditingController(text: widget.user.address ?? '');
    _organisationController = TextEditingController(text: widget.user.affiliatedOrganisation ?? '');
    _designationController = TextEditingController(text: widget.user.currentDesignation ?? '');
    _ugCollegeController = TextEditingController(text: widget.user.ugCollege ?? '');
    _pgCollegeController = TextEditingController(text: widget.user.pgCollege ?? '');
    _originalDob = _parseDob(widget.user.dateOfBirth);
    _selectedDob = _originalDob;
    // Capitalize gender to match dropdown options
    _selectedGender = widget.user.gender != null
        ? widget.user.gender!.substring(0, 1).toUpperCase() +
            widget.user.gender!.substring(1).toLowerCase()
        : null;
    _rules = ProfileFieldsService().cached;
    _loadRules();
  }

  Future<void> _loadRules() async {
    ProfileFieldRules rules;
    try {
      rules = await (widget.loadRules ?? () => ProfileFieldsService().getRules())();
    } catch (_) {
      rules = ProfileFieldRules.fallback();
    }
    if (mounted) setState(() => _rules = rules);
  }

  /// The stored date of birth as a calendar day (the server keeps midnight UTC).
  static DateTime? _parseDob(String? value) {
    if (value == null || value.trim().isEmpty) return null;
    final parsed = DateTime.tryParse(value.trim());
    if (parsed == null) return null;
    return DateTime(parsed.year, parsed.month, parsed.day);
  }

  static bool _sameDay(DateTime? a, DateTime? b) =>
      a == null ? b == null : b != null && a.year == b.year && a.month == b.month && a.day == b.day;

  Future<void> _pickDateOfBirth() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDob ?? DateTime(now.year - 25),
      firstDate: DateTime(1940),
      lastDate: now,
      helpText: 'Select Date of Birth',
    );
    if (picked != null && mounted) {
      setState(() {
        _selectedDob = picked;
        _error = null;
      });
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _addressController.dispose();
    _organisationController.dispose();
    _designationController.dispose();
    _ugCollegeController.dispose();
    _pgCollegeController.dispose();
    super.dispose();
  }

  Future<void> _handleSave() async {
    if (!_formKey.currentState!.validate()) {
      return;
    }

    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final updateData = <String, dynamic>{};
      final rules = _rules ?? ProfileFieldRules.fallback();

      // Only include fields that have changed, and only details that are asked
      if (_nameController.text.trim() != widget.user.name) {
        updateData['name'] = _nameController.text.trim();
      }
      if (rules.isAsked('date_of_birth') && !_sameDay(_selectedDob, _originalDob) && _selectedDob != null) {
        updateData['date_of_birth'] = DateFormat('yyyy-MM-dd').format(_selectedDob!);
      }
      // Compare normalized gender values (lowercase)
      final originalGender = widget.user.gender?.toLowerCase();
      final newGender = _selectedGender?.toLowerCase();
      if (rules.isAsked('gender') && newGender != originalGender) {
        updateData['gender'] = newGender;
      }
      void text(String key, TextEditingController controller, String? original) {
        if (!rules.isAsked(key)) return;
        final value = controller.text.trim();
        if (value != (original ?? '')) updateData[key] = value.isEmpty ? null : value;
      }
      text('address', _addressController, widget.user.address);
      text('ug_college', _ugCollegeController, widget.user.ugCollege);
      text('pg_college', _pgCollegeController, widget.user.pgCollege);
      text('affiliated_organisation', _organisationController, widget.user.affiliatedOrganisation);
      text('current_designation', _designationController, widget.user.currentDesignation);

      if (updateData.isEmpty) {
        // No changes made
        if (mounted) {
          context.pop();
        }
        return;
      }

      await _userService.updateProfile(updateData);

      if (mounted) {
        // Refresh AuthProvider so dashboard and other screens show updated name
        context.read<AuthProvider>().refreshUser();
        showAppDialog(context, message: 'Profile updated successfully', type: AppDialogType.info);
        context.pop(true); // Return true to indicate profile was updated
      }
    } catch (e) {
      setState(() {
        _error = e.toString().replaceAll('Exception: ', '');
        _isLoading = false;
      });
    }
  }

  /// A field that differs from the saved profile (the same comparison as
  /// [_handleSave]); nothing while a save is running.
  bool _hasUnsavedEdits() {
    if (_isLoading) return false;
    final user = widget.user;
    return _nameController.text.trim() != (user.name ?? '').trim() ||
        _selectedGender?.toLowerCase() != user.gender?.toLowerCase() ||
        !_sameDay(_selectedDob, _originalDob) ||
        _addressController.text.trim() != (user.address ?? '').trim() ||
        _ugCollegeController.text.trim() != (user.ugCollege ?? '').trim() ||
        _pgCollegeController.text.trim() != (user.pgCollege ?? '').trim() ||
        _organisationController.text.trim() != (user.affiliatedOrganisation ?? '').trim() ||
        _designationController.text.trim() != (user.currentDesignation ?? '').trim();
  }

  @override
  Widget build(BuildContext context) {
    final themeProvider = Provider.of<ThemeProvider>(context);
    final isDark = themeProvider.isDarkMode;
    final isTablet = ResponsiveHelper.isTablet(context);

    final backgroundColor = isDark ? AppColors.darkBackground : Colors.white;
    final cardColor = isDark ? AppColors.darkCardBackground : const Color(0xFFF5F5F5);
    final textColor = isDark ? AppColors.darkTextPrimary : const Color(0xFF000000);
    final secondaryTextColor = isDark ? AppColors.darkTextSecondary : const Color(0xFF888888);
    final borderColor = isDark ? AppColors.darkDivider : const Color(0xFFE0E0E0);

    // Back asks before dropping edits (typing alone arms it).
    return UnsavedChangesGuard(
      hasChanges: _hasUnsavedEdits,
      listenable: Listenable.merge([
        _nameController,
        _addressController,
        _organisationController,
        _designationController,
        _ugCollegeController,
        _pgCollegeController,
      ]),
      child: Scaffold(
      backgroundColor: backgroundColor,
      body: SafeArea(
        child: Column(
          children: [
            // Header
            Padding(
              padding: EdgeInsets.all(isTablet ? 20 : 16),
              child: Row(
                children: [
                  AppBackButton(color: textColor, height: isTablet ? 50 : 40),
                  SizedBox(width: isTablet ? 16 : 12),
                  Text(
                    'Edit Profile',
                    style: TextStyle(
                      fontFamily: 'SF Pro Display',
                      fontWeight: FontWeight.w600,
                      fontSize: isTablet ? 24 : 20,
                      color: textColor,
                    ),
                  ),
                ],
              ),
            ),

            // Form
            Expanded(
              child: SingleChildScrollView(
                padding: EdgeInsets.symmetric(horizontal: isTablet ? 20 : 16),
                child: Form(
                  key: _formKey,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (_error != null) ...[
                        Container(
                          padding: EdgeInsets.all(isTablet ? 16 : 12),
                          decoration: BoxDecoration(
                            color: Colors.red.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(isTablet ? 12 : 8),
                            border: Border.all(color: Colors.red.withValues(alpha: 0.3)),
                          ),
                          child: Row(
                            children: [
                              Icon(Icons.error_outline, color: Colors.red, size: isTablet ? 24 : 20),
                              SizedBox(width: isTablet ? 12 : 8),
                              Expanded(
                                child: Text(
                                  _error!,
                                  style: TextStyle(
                                    color: Colors.red,
                                    fontSize: isTablet ? 15 : 14,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        SizedBox(height: isTablet ? 24 : 20),
                      ],

                      // Name Field
                      _fieldLabel('Full Name', ProfileFieldRule.required, textColor, secondaryTextColor, isTablet),
                      SizedBox(height: isTablet ? 10 : 8),
                      TextFormField(
                        controller: _nameController,
                        style: TextStyle(fontSize: isTablet ? 17 : 16, color: textColor),
                        decoration: InputDecoration(
                          hintText: 'Enter your full name',
                          hintStyle: TextStyle(color: secondaryTextColor),
                          filled: true,
                          fillColor: cardColor,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(isTablet ? 14 : 12),
                            borderSide: BorderSide(color: borderColor),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(isTablet ? 14 : 12),
                            borderSide: BorderSide(color: borderColor),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(isTablet ? 14 : 12),
                            borderSide: const BorderSide(color: AppColors.primaryBlue, width: 2),
                          ),
                          errorBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(isTablet ? 14 : 12),
                            borderSide: const BorderSide(color: Colors.red),
                          ),
                          contentPadding: EdgeInsets.symmetric(
                            horizontal: isTablet ? 18 : 16,
                            vertical: isTablet ? 18 : 16,
                          ),
                        ),
                        validator: (value) {
                          if (value == null || value.trim().isEmpty) {
                            return 'Name is required';
                          }
                          if (value.trim().length < 2) {
                            return 'Name must be at least 2 characters';
                          }
                          if (value.trim().length > 100) {
                            return 'Name must not exceed 100 characters';
                          }
                          return null;
                        },
                      ),

                      SizedBox(height: isTablet ? 24 : 20),

                      // Read-only fields section
                      _buildReadOnlyField(
                        label: 'Phone',
                        value: widget.user.phoneNumber,
                        icon: Icons.phone_outlined,
                        cardColor: cardColor,
                        borderColor: borderColor,
                        textColor: textColor,
                        secondaryTextColor: secondaryTextColor,
                        isTablet: isTablet,
                      ),

                      SizedBox(height: isTablet ? 24 : 20),

                      _buildReadOnlyField(
                        label: 'Student ID',
                        value: widget.user.studentId ?? 'Not assigned',
                        icon: Icons.badge_outlined,
                        cardColor: cardColor,
                        borderColor: borderColor,
                        textColor: textColor,
                        secondaryTextColor: secondaryTextColor,
                        isTablet: isTablet,
                      ),

                      SizedBox(height: isTablet ? 24 : 20),

                      _buildReadOnlyField(
                        label: 'Email',
                        value: widget.user.email ?? 'Not set',
                        icon: Icons.mail_outline,
                        cardColor: cardColor,
                        borderColor: borderColor,
                        textColor: textColor,
                        secondaryTextColor: secondaryTextColor,
                        isTablet: isTablet,
                      ),

                      SizedBox(height: isTablet ? 10 : 8),
                      Text(
                        'Your phone number, student ID and email cannot be changed.',
                        style: TextStyle(
                          fontFamily: 'SF Pro Display',
                          fontSize: isTablet ? 14 : 12,
                          color: secondaryTextColor,
                        ),
                      ),

                      SizedBox(height: isTablet ? 24 : 20),

                      // The details the admin asks for, in the server's order
                      ..._buildDetails(
                        isDark: isDark,
                        isTablet: isTablet,
                        cardColor: cardColor,
                        textColor: textColor,
                        secondaryTextColor: secondaryTextColor,
                        borderColor: borderColor,
                      ),

                      SizedBox(height: isTablet ? 40 : 32),
                    ],
                  ),
                ),
              ),
            ),

            // Save Button
            Container(
              padding: EdgeInsets.all(isTablet ? 20 : 16),
              decoration: BoxDecoration(
                color: backgroundColor,
                border: Border(
                  top: BorderSide(color: borderColor, width: 1),
                ),
              ),
              child: SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: _isLoading ? null : _handleSave,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primaryBlue,
                    foregroundColor: Colors.white,
                    padding: EdgeInsets.symmetric(vertical: isTablet ? 18 : 16),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(isTablet ? 14 : 12),
                    ),
                    elevation: 0,
                  ),
                  child: _isLoading
                      ? SizedBox(
                          height: isTablet ? 22 : 20,
                          width: isTablet ? 22 : 20,
                          child: const CircularProgressIndicator(
                            strokeWidth: 2,
                            valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                          ),
                        )
                      : Text(
                          'Save Changes',
                          style: TextStyle(
                            fontFamily: 'SF Pro Display',
                            fontWeight: FontWeight.w600,
                            fontSize: isTablet ? 18 : 16,
                          ),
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

  /// A detail's label with its marker: " *" when required, "(optional)" when not.
  Widget _fieldLabel(String label, ProfileFieldRule rule, Color textColor, Color secondaryTextColor, bool isTablet) {
    return Text.rich(
      TextSpan(
        text: label,
        children: [
          if (rule == ProfileFieldRule.required)
            const TextSpan(text: ' *', style: TextStyle(color: AppColors.primaryBlue)),
          if (rule == ProfileFieldRule.optional)
            TextSpan(
              text: ' (optional)',
              style: TextStyle(fontWeight: FontWeight.w400, color: secondaryTextColor),
            ),
        ],
      ),
      style: TextStyle(
        fontFamily: 'SF Pro Display',
        fontWeight: FontWeight.w500,
        fontSize: isTablet ? 16 : 14,
        color: textColor,
      ),
    );
  }

  InputDecoration _inputDecoration({
    required String hint,
    required bool isTablet,
    required Color cardColor,
    required Color borderColor,
    required Color secondaryTextColor,
  }) {
    final radius = BorderRadius.circular(isTablet ? 14 : 12);
    return InputDecoration(
      hintText: hint,
      hintStyle: TextStyle(color: secondaryTextColor),
      filled: true,
      fillColor: cardColor,
      border: OutlineInputBorder(borderRadius: radius, borderSide: BorderSide(color: borderColor)),
      enabledBorder: OutlineInputBorder(borderRadius: radius, borderSide: BorderSide(color: borderColor)),
      focusedBorder: OutlineInputBorder(borderRadius: radius, borderSide: const BorderSide(color: AppColors.primaryBlue, width: 2)),
      errorBorder: OutlineInputBorder(borderRadius: radius, borderSide: const BorderSide(color: Colors.red)),
      contentPadding: EdgeInsets.symmetric(
        horizontal: isTablet ? 18 : 16,
        vertical: isTablet ? 18 : 16,
      ),
    );
  }

  /// A required detail that was filled in cannot be emptied (the server
  /// refuses it too). One that was never filled is not forced here: the
  /// profile is asked once, at the first sign-in.
  String? Function(String?) _keepRequired(String key, String? original) => (value) {
        final rules = _rules ?? ProfileFieldRules.fallback();
        if (rules.isRequired(key) && (original ?? '').trim().isNotEmpty && (value ?? '').trim().isEmpty) {
          return '${rules.label(key)} is required';
        }
        return null;
      };

  /// Date of birth, gender, address, colleges, organisation and designation:
  /// the ones asked, each with its marker.
  List<Widget> _buildDetails({
    required bool isDark,
    required bool isTablet,
    required Color cardColor,
    required Color textColor,
    required Color secondaryTextColor,
    required Color borderColor,
  }) {
    final rules = _rules;
    if (rules == null) {
      return [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 32),
          child: Center(
            child: Semantics(
              label: 'Loading your details',
              child: const SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(strokeWidth: 2.5),
              ),
            ),
          ),
        ),
      ];
    }
    final inputStyle = TextStyle(fontSize: isTablet ? 17 : 16, color: textColor);
    InputDecoration decoration(String hint) => _inputDecoration(
          hint: hint,
          isTablet: isTablet,
          cardColor: cardColor,
          borderColor: borderColor,
          secondaryTextColor: secondaryTextColor,
        );
    Widget tapBox({required String text, required bool empty, required IconData icon, required VoidCallback onTap, int maxLines = 1}) {
      return GestureDetector(
        onTap: onTap,
        child: Container(
          width: double.infinity,
          padding: EdgeInsets.symmetric(
            horizontal: isTablet ? 18 : 16,
            vertical: isTablet ? 18 : 16,
          ),
          decoration: BoxDecoration(
            color: cardColor,
            borderRadius: BorderRadius.circular(isTablet ? 14 : 12),
            border: Border.all(color: borderColor),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  text,
                  style: TextStyle(
                    fontSize: isTablet ? 17 : 16,
                    color: empty ? secondaryTextColor : textColor,
                  ),
                  maxLines: maxLines,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              Icon(icon, size: isTablet ? 24 : 20, color: AppColors.primaryBlue),
            ],
          ),
        ),
      );
    }

    Widget textField(String key, TextEditingController controller, String hint, String? original) => TextFormField(
          controller: controller,
          style: inputStyle,
          maxLength: 200,
          buildCounter: (_, {required currentLength, required isFocused, maxLength}) => null,
          decoration: decoration(hint),
          validator: _keepRequired(key, original),
        );

    final fields = <String, Widget>{
      'date_of_birth': tapBox(
        text: _selectedDob == null ? 'Tap to pick your date of birth' : DateFormat('dd/MM/yyyy').format(_selectedDob!),
        empty: _selectedDob == null,
        icon: Icons.calendar_today_outlined,
        onTap: _pickDateOfBirth,
      ),
      'gender': DropdownButtonFormField<String>(
        initialValue: _selectedGender,
        style: inputStyle,
        decoration: decoration('Select gender'),
        dropdownColor: isDark ? AppColors.darkCardBackground : Colors.white,
        items: _genderOptions.map((gender) {
          return DropdownMenuItem<String>(
            value: gender,
            child: Text(gender),
          );
        }).toList(),
        onChanged: (value) {
          setState(() {
            _selectedGender = value;
          });
        },
      ),
      // Address (tap to open map picker)
      'address': tapBox(
        text: _addressController.text.isEmpty ? 'Tap to pick your address' : _addressController.text,
        empty: _addressController.text.isEmpty,
        icon: Icons.location_on_outlined,
        maxLines: 2,
        onTap: () async {
          final result = await context.push<String>('/map-address-picker');
          if (result != null && result.isNotEmpty && mounted) {
            setState(() {
              _addressController.text = result;
            });
          }
        },
      ),
      'ug_college': textField('ug_college', _ugCollegeController, 'Enter your UG college', widget.user.ugCollege),
      'pg_college': textField('pg_college', _pgCollegeController, 'Enter your PG college', widget.user.pgCollege),
      'affiliated_organisation': textField('affiliated_organisation', _organisationController, 'Enter your organisation', widget.user.affiliatedOrganisation),
      'current_designation': textField('current_designation', _designationController, 'Enter your designation', widget.user.currentDesignation),
    };

    final out = <Widget>[];
    for (final key in rules.askedKeys) {
      final field = fields[key];
      if (field == null) continue;
      if (out.isNotEmpty) out.add(SizedBox(height: isTablet ? 24 : 20));
      out
        ..add(_fieldLabel(rules.label(key), rules.ruleFor(key), textColor, secondaryTextColor, isTablet))
        ..add(SizedBox(height: isTablet ? 10 : 8))
        ..add(field);
    }
    return out;
  }

  Widget _buildReadOnlyField({
    required String label,
    required String value,
    required IconData icon,
    required Color cardColor,
    required Color borderColor,
    required Color textColor,
    required Color secondaryTextColor,
    required bool isTablet,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            fontFamily: 'SF Pro Display',
            fontWeight: FontWeight.w500,
            fontSize: isTablet ? 16 : 14,
            color: secondaryTextColor,
          ),
        ),
        SizedBox(height: isTablet ? 10 : 8),
        Container(
          width: double.infinity,
          padding: EdgeInsets.symmetric(
            horizontal: isTablet ? 18 : 16,
            vertical: isTablet ? 18 : 16,
          ),
          decoration: BoxDecoration(
            color: cardColor.withValues(alpha: 0.5),
            borderRadius: BorderRadius.circular(isTablet ? 14 : 12),
            border: Border.all(color: borderColor.withValues(alpha: 0.5)),
          ),
          child: Row(
            children: [
              Icon(
                icon,
                size: isTablet ? 22 : 18,
                color: secondaryTextColor,
              ),
              SizedBox(width: isTablet ? 12 : 10),
              Expanded(
                child: Text(
                  value,
                  style: TextStyle(
                    fontFamily: 'SF Pro Display',
                    fontSize: isTablet ? 17 : 16,
                    color: secondaryTextColor,
                  ),
                ),
              ),
              Icon(
                Icons.lock_outline,
                size: isTablet ? 18 : 16,
                color: secondaryTextColor.withValues(alpha: 0.5),
                semanticLabel: 'Cannot be changed',
              ),
            ],
          ),
        ),
      ],
    );
  }
}
