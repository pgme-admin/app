import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:pgme/core/models/profile_field_rules.dart';
import 'package:pgme/core/services/profile_fields_service.dart';
import 'package:pgme/core/widgets/app_dialog.dart';
import 'package:pgme/features/auth/providers/auth_provider.dart';
import 'package:pgme/core/utils/responsive_helper.dart';
import 'package:pgme/core/widgets/tappable.dart';

/// The profile a student fills in once, at the first sign-in. Which details
/// it asks, and which are required, come from the server (admin: Settings >
/// Student Profile Fields); without them it asks everything, as before.
class DataCollectionScreen extends StatefulWidget {
  const DataCollectionScreen({super.key, this.loadRules});

  /// Where the rules come from (tests); the server by default.
  final Future<ProfileFieldRules> Function()? loadRules;

  @override
  State<DataCollectionScreen> createState() => _DataCollectionScreenState();
}

class _DataCollectionScreenState extends State<DataCollectionScreen> {
  final _formKey = GlobalKey<FormState>();
  final TextEditingController _firstNameController = TextEditingController();
  final TextEditingController _lastNameController = TextEditingController();
  final TextEditingController _emailController = TextEditingController();
  final TextEditingController _dobController = TextEditingController();
  final TextEditingController _addressController = TextEditingController();
  final TextEditingController _ugCollegeController = TextEditingController();
  final TextEditingController _pgCollegeController = TextEditingController();
  final TextEditingController _organisationController = TextEditingController();
  final TextEditingController _designationController = TextEditingController();
  DateTime? _selectedDob;
  String? _selectedGender;
  bool _isLoading = false;

  /// Null until the rules arrive (the fields wait for them, so nothing jumps).
  ProfileFieldRules? _rules;

  // Colors
  static const Color _darkBlue = Color(0xFF0000D1);
  static const Color _labelColor = Color(0xFF78828A);
  static const Color _hintColor = Color(0xFFAAAAAA);

  static const List<String> _genderOptions = ['Male', 'Female', 'Other'];

  @override
  void initState() {
    super.initState();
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

  @override
  void dispose() {
    _firstNameController.dispose();
    _lastNameController.dispose();
    _emailController.dispose();
    _dobController.dispose();
    _addressController.dispose();
    _ugCollegeController.dispose();
    _pgCollegeController.dispose();
    _organisationController.dispose();
    _designationController.dispose();
    super.dispose();
  }

  /// Anything typed or picked on the form, which Back would drop.
  bool _hasSignUpInput() =>
      _selectedDob != null ||
      _selectedGender != null ||
      [
        _firstNameController,
        _lastNameController,
        _emailController,
        _addressController,
        _ugCollegeController,
        _pgCollegeController,
        _organisationController,
        _designationController,
      ].any((c) => c.text.trim().isNotEmpty);

  void _showSuccessDialog() {
    final isTablet = ResponsiveHelper.isTablet(context);
    final dialogWidth = isTablet ? 440.0 : 327.0;
    final checkSize = isTablet ? 120.0 : 100.0;
    final checkIconSize = isTablet ? 60.0 : 50.0;
    final titleSize = isTablet ? 30.0 : 24.0;
    final subtitleSize = isTablet ? 18.0 : 14.0;
    final btnWidth = isTablet ? 380.0 : 275.0;
    final btnHeight = isTablet ? 68.0 : 56.0;
    final btnFontSize = isTablet ? 20.0 : 16.0;
    final btnRadius = isTablet ? 32.0 : 24.0;
    final dialogPadding = isTablet ? 40.0 : 32.0;
    final dialogRadius = isTablet ? 30.0 : 24.0;

    showDialog(
      context: context,
      barrierDismissible: false,
      barrierColor: Colors.transparent,
      builder: (BuildContext context) {
        return BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
          child: Dialog(
            backgroundColor: Colors.transparent,
            elevation: 0,
            child: Container(
              width: dialogWidth,
              padding: EdgeInsets.all(dialogPadding),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(dialogRadius),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Green checkmark circle
                  Container(
                    width: checkSize,
                    height: checkSize,
                    decoration: const BoxDecoration(
                      color: Color(0xFF4CD964),
                      shape: BoxShape.circle,
                    ),
                    child: Center(
                      child: Icon(
                        Icons.check,
                        color: Colors.white,
                        size: checkIconSize,
                      ),
                    ),
                  ),

                  const SizedBox(height: 24),

                  // Success title
                  Text(
                    'Profile completed\nsuccessfully',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontFamily: 'Poppins',
                      fontSize: titleSize,
                      fontWeight: FontWeight.w700,
                      height: 1.33,
                      letterSpacing: 0.12,
                      color: Colors.black,
                    ),
                  ),

                  const SizedBox(height: 16),

                  // Subtitle
                  Text(
                    'Your account has been set up.\nLet\'s get started!',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontFamily: 'Poppins',
                      fontSize: subtitleSize,
                      fontWeight: FontWeight.w500,
                      height: 1.57,
                      letterSpacing: 0.07,
                      color: _labelColor,
                    ),
                  ),

                  const SizedBox(height: 24),

                  // Continue button
                  SizedBox(
                    width: btnWidth,
                    height: btnHeight,
                    child: ElevatedButton(
                      onPressed: () {
                        Navigator.of(context).pop();
                        context.go('/subject-selection');
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: _darkBlue,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(btnRadius),
                        ),
                        elevation: 0,
                        padding: EdgeInsets.zero,
                        alignment: Alignment.center,
                      ),
                      child: Text(
                        'Continue',
                        style: TextStyle(
                          fontFamily: 'Poppins',
                          fontSize: btnFontSize,
                          fontWeight: FontWeight.w600,
                          height: 1.0,
                          letterSpacing: 0.08,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _pickDateOfBirth() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDob ?? DateTime(now.year - 25),
      firstDate: DateTime(1940),
      lastDate: now,
      helpText: 'Select Date of Birth',
    );
    if (picked != null) {
      setState(() {
        _selectedDob = picked;
        _dobController.text = DateFormat('dd/MM/yyyy').format(picked);
      });
    }
  }

  Future<void> _openMapPicker() async {
    final result = await context.push<String>('/map-address-picker');
    if (result != null && result.isNotEmpty && mounted) {
      setState(() {
        _addressController.text = result;
      });
    }
  }

  Future<void> _submitData() async {
    // Every required detail that is empty, named (the field errors on this
    // screen have no visible text, so a silent refusal told the student
    // nothing). The server checks the same rules.
    final rules = _rules ?? ProfileFieldRules.fallback();
    final errors = <String>[
      if (_firstNameController.text.trim().isEmpty) 'First Name',
      if (_lastNameController.text.trim().isEmpty) 'Last Name',
      if (_emailController.text.trim().isEmpty) 'E-mail',
      ...rules.missingRequired({
        'date_of_birth': _selectedDob == null ? null : _dobController.text,
        'gender': _selectedGender,
        'address': _addressController.text,
        'ug_college': _ugCollegeController.text,
        'pg_college': _pgCollegeController.text,
        'affiliated_organisation': _organisationController.text,
        'current_designation': _designationController.text,
      }),
    ];

    if (errors.isNotEmpty) {
      _formKey.currentState?.validate();
      showAppDialog(context, message: 'Please fill in: ${errors.join(', ')}');
      return;
    }

    // What is left for the field validators: the email's format.
    if (!_formKey.currentState!.validate()) {
      debugPrint('Form validation failed');
      showAppDialog(context, message: 'Please enter a valid email address');
      return;
    }

    setState(() => _isLoading = true);

    try {
      final provider = context.read<AuthProvider>();

      // Only what is asked (an empty optional detail is not sent).
      String? asked(String key, String? value) => rules.isAsked(key) ? value : null;
      debugPrint('Submitting profile data...');
      await provider.updateProfile(
        name: '${_firstNameController.text.trim()} ${_lastNameController.text.trim()}',
        email: _emailController.text.trim(),
        dateOfBirth: asked('date_of_birth', _selectedDob == null ? null : DateFormat('yyyy-MM-dd').format(_selectedDob!)),
        gender: asked('gender', _selectedGender?.toLowerCase()),
        address: asked('address', _addressController.text.trim()),
        ugCollege: asked('ug_college', _ugCollegeController.text.trim()),
        pgCollege: asked('pg_college', _pgCollegeController.text.trim()),
        affiliatedOrganisation: asked('affiliated_organisation', _organisationController.text.trim()),
        currentDesignation: asked('current_designation', _designationController.text.trim()),
      );

      debugPrint('Profile updated successfully, showing dialog');
      if (mounted) {
        setState(() => _isLoading = false);
        _showSuccessDialog();
      }
    } catch (e) {
      debugPrint('Error updating profile: $e');
      if (mounted) {
        setState(() => _isLoading = false);
        showAppDialog(context, message: e.toString().replaceAll('Exception: ', ''));
      }
    }
  }

  /// A field's label with its marker: " *" when required, "(optional)" when not.
  Widget _fieldLabel(String label, ProfileFieldRule rule, double labelSize) {
    final style = TextStyle(
      fontFamily: 'Poppins',
      fontSize: labelSize,
      fontWeight: FontWeight.w500,
      height: 1.57,
      letterSpacing: 0.07,
      color: Colors.white,
    );
    return Text.rich(
      TextSpan(
        text: label,
        children: [
          if (rule == ProfileFieldRule.required)
            const TextSpan(text: ' *', style: TextStyle(color: Color(0xFF00C2FF))),
          if (rule == ProfileFieldRule.optional)
            TextSpan(
              text: ' (optional)',
              style: TextStyle(fontWeight: FontWeight.w400, color: Colors.white.withValues(alpha: 0.75)),
            ),
        ],
      ),
      style: style,
    );
  }

  /// "Required" when the rule says so and nothing was typed.
  String? Function(String?)? _ruleValidator(ProfileFieldRule rule) => rule == ProfileFieldRule.required
      ? (value) => (value == null || value.trim().isEmpty) ? 'Required' : null
      : null;

  Widget _buildTextField({
    required String label,
    required String hint,
    required TextEditingController controller,
    required bool isTablet,
    required double fieldWidth,
    required double fieldHeight,
    required double labelSize,
    required double inputSize,
    required double hintSize,
    required double fieldRadius,
    TextInputType keyboardType = TextInputType.text,
    String? Function(String?)? validator,
    int maxLines = 1,
    Widget? trailingWidget,
    FocusNode? focusNode,
    ProfileFieldRule rule = ProfileFieldRule.required,
  }) {
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(fieldRadius),
      borderSide: BorderSide.none,
    );

    return SizedBox(
      width: fieldWidth,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _fieldLabel(label, rule, labelSize),
          SizedBox(height: isTablet ? 10 : 8),
          SizedBox(
            height: maxLines > 1 ? null : fieldHeight,
            child: TextFormField(
              controller: controller,
              keyboardType: keyboardType,
              validator: validator,
              maxLines: maxLines,
              style: TextStyle(
                fontFamily: 'Poppins',
                fontSize: inputSize,
                fontWeight: FontWeight.w400,
                color: const Color(0xFF333333),
              ),
              focusNode: focusNode,
              decoration: InputDecoration(
                hintText: hint,
                hintStyle: TextStyle(
                  fontFamily: 'Poppins',
                  fontSize: hintSize,
                  fontWeight: FontWeight.w400,
                  color: _hintColor,
                ),
                filled: true,
                fillColor: Colors.white,
                border: border,
                enabledBorder: border,
                focusedBorder: border,
                errorBorder: border,
                focusedErrorBorder: border,
                contentPadding: EdgeInsets.symmetric(
                  horizontal: isTablet ? 22 : 16,
                  vertical: isTablet ? 18 : 14,
                ),
                errorStyle: const TextStyle(height: 0, fontSize: 0),
                suffixIcon: trailingWidget,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildGenderSelector({
    required bool isTablet,
    required double fieldWidth,
    required double fieldHeight,
    required double labelSize,
    required double inputSize,
    required double hintSize,
    required double fieldRadius,
    String label = 'Gender',
    ProfileFieldRule rule = ProfileFieldRule.required,
  }) {
    return SizedBox(
      width: fieldWidth,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _fieldLabel(label, rule, labelSize),
          SizedBox(height: isTablet ? 10 : 8),
          Container(
            height: fieldHeight,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(fieldRadius),
            ),
            padding: EdgeInsets.symmetric(horizontal: isTablet ? 22 : 16),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                value: _selectedGender,
                hint: Text(
                  'Select your gender',
                  style: TextStyle(
                    fontFamily: 'Poppins',
                    fontSize: hintSize,
                    fontWeight: FontWeight.w400,
                    color: _hintColor,
                  ),
                ),
                icon: Icon(
                  Icons.keyboard_arrow_down,
                  color: _hintColor,
                  size: isTablet ? 28 : 24,
                ),
                isExpanded: true,
                style: TextStyle(
                  fontFamily: 'Poppins',
                  fontSize: inputSize,
                  fontWeight: FontWeight.w400,
                  color: const Color(0xFF333333),
                ),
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
            ),
          ),
        ],
      ),
    );
  }

  /// Sign-up illustration: person with edit/pencil badge (tablet only)
  Widget _buildSignUpIllustration(double size) {
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          // Outer glow ring
          Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.12),
                width: 1.5,
              ),
            ),
          ),
          // Main circle with person icon
          Container(
            width: size * 0.72,
            height: size * 0.72,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.white.withValues(alpha: 0.15),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.25),
                width: 2,
              ),
            ),
            child: Icon(
              Icons.person_outline_rounded,
              size: size * 0.42,
              color: Colors.white.withValues(alpha: 0.9),
            ),
          ),
          // Edit badge (bottom-right)
          Positioned(
            right: size * 0.12,
            bottom: size * 0.10,
            child: Container(
              width: size * 0.30,
              height: size * 0.30,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: const Color(0xFF00C2FF),
                border: Border.all(
                  color: const Color(0xFF0033CC),
                  width: 2.5,
                ),
              ),
              child: Icon(
                Icons.edit_rounded,
                size: size * 0.15,
                color: Colors.white,
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottomPadding = MediaQuery.of(context).padding.bottom;
    final keyboardHeight = MediaQuery.of(context).viewInsets.bottom;
    final isTablet = ResponsiveHelper.isTablet(context);

    // Responsive sizes
    final fieldWidth = isTablet ? 520.0 : 327.0;
    final fieldHeight = isTablet ? 62.0 : 52.0;
    final fieldRadius = isTablet ? 28.0 : 24.0;
    final labelSize = isTablet ? 18.0 : 14.0;
    final inputSize = isTablet ? 18.0 : 16.0;
    final hintSize = isTablet ? 16.0 : 14.0;
    final backBtnSize = isTablet ? 52.0 : 48.0;
    final signUpTitleSize = isTablet ? 32.0 : 28.0;
    final completeTitleSize = isTablet ? 28.0 : 24.0;
    final completeSubSize = isTablet ? 16.0 : 14.0;
    final submitBtnWidth = isTablet ? 520.0 : 327.0;
    final submitBtnHeight = isTablet ? 78.0 : 56.0;
    final submitBtnFontSize = isTablet ? 21.0 : 16.0;
    final submitBtnRadius = isTablet ? 32.0 : 24.0;
    final fieldGap = isTablet ? 20.0 : 16.0;
    final hPadding = isTablet ? 32.0 : 24.0;
    final rules = _rules;

    // Back (button, Android, never a swipe: nothing is under this screen)
    // always goes to the phone number screen, asking first when the form
    // has something in it.
    return UnsavedChangesGuard(
      interceptAlways: true,
      hasChanges: _hasSignUpInput,
      listenable: Listenable.merge([
        _firstNameController,
        _lastNameController,
        _emailController,
        _addressController,
        _ugCollegeController,
        _pgCollegeController,
        _organisationController,
        _designationController,
      ]),
      onLeave: (context) => context.go('/login'),
      child: Scaffold(
      body: Container(
        width: double.infinity,
        height: double.infinity,
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF0033CC), Color(0xFF0033CC)],
          ),
        ),
        child: SafeArea(
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(hPadding, 12, hPadding, keyboardHeight > 0 ? keyboardHeight + 16 : bottomPadding + 24),
            child: Center(
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Back button and title row
                    Row(
                      children: [
                        // Back button: to the phone number screen, through
                        // the guard below (asks first when something was
                        // typed), the same as Android's Back.
                        AppBackButton(color: Colors.white, height: backBtnSize),
                        Expanded(
                          child: Center(
                            child: Text(
                              'Sign Up',
                              style: TextStyle(
                                fontFamily: 'Poppins',
                                fontSize: signUpTitleSize,
                                fontWeight: FontWeight.w700,
                                height: 1.0,
                                letterSpacing: 0.14,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ),
                        // Spacer to balance
                        const SizedBox(width: AppBackButton.defaultBoxSize),
                      ],
                    ),

                    // Illustration (tablet only)
                    if (isTablet) ...[
                      const SizedBox(height: 16),
                      Center(child: _buildSignUpIllustration(110)),
                      const SizedBox(height: 12),
                    ] else
                      const SizedBox(height: 32),

                    // Complete your account title
                    Center(
                      child: Text(
                        'Complete your account',
                        style: TextStyle(
                          fontFamily: 'Poppins',
                          fontSize: completeTitleSize,
                          fontWeight: FontWeight.w700,
                          height: 1.2,
                          letterSpacing: 0.12,
                          color: Colors.white,
                        ),
                      ),
                    ),

                    SizedBox(height: isTablet ? 2 : 8),

                    // Subtitle
                    Center(
                      child: Text(
                        'Tell us a bit about yourself',
                        style: TextStyle(
                          fontFamily: 'Poppins',
                          fontSize: completeSubSize,
                          fontWeight: FontWeight.w400,
                          color: const Color(0xFF00C2FF),
                        ),
                      ),
                    ),

                    SizedBox(height: isTablet ? 24 : 32),

                    if (rules == null)
                      // The rules are on their way: no field jumps in or out later.
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 48),
                        child: Center(
                          child: Semantics(
                            label: 'Loading the form',
                            child: const SizedBox(
                              width: 28,
                              height: 28,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.5,
                                valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                              ),
                            ),
                          ),
                        ),
                      )
                    else ...[
                      // First Name
                      Center(
                        child: _buildTextField(
                          label: 'First Name',
                          hint: 'Enter your first name',
                          controller: _firstNameController,
                          isTablet: isTablet,
                          fieldWidth: fieldWidth,
                          fieldHeight: fieldHeight,
                          labelSize: labelSize,
                          inputSize: inputSize,
                          hintSize: hintSize,
                          fieldRadius: fieldRadius,
                          validator: (value) {
                            if (value == null || value.trim().isEmpty) {
                              return 'Required';
                            }
                            return null;
                          },
                        ),
                      ),

                      SizedBox(height: fieldGap),

                      // Last Name
                      Center(
                        child: _buildTextField(
                          label: 'Last Name',
                          hint: 'Enter your last name',
                          controller: _lastNameController,
                          isTablet: isTablet,
                          fieldWidth: fieldWidth,
                          fieldHeight: fieldHeight,
                          labelSize: labelSize,
                          inputSize: inputSize,
                          hintSize: hintSize,
                          fieldRadius: fieldRadius,
                          validator: (value) {
                            if (value == null || value.trim().isEmpty) {
                              return 'Required';
                            }
                            return null;
                          },
                        ),
                      ),

                      SizedBox(height: fieldGap),

                      // E-mail
                      Center(
                        child: _buildTextField(
                          label: 'E-mail',
                          hint: 'Enter your email',
                          controller: _emailController,
                          isTablet: isTablet,
                          fieldWidth: fieldWidth,
                          fieldHeight: fieldHeight,
                          labelSize: labelSize,
                          inputSize: inputSize,
                          hintSize: hintSize,
                          fieldRadius: fieldRadius,
                          keyboardType: TextInputType.emailAddress,
                          validator: (value) {
                            if (value == null || value.trim().isEmpty) {
                              return 'Required';
                            }
                            if (!RegExp(r'^[\w-\.]+@([\w-]+\.)+[\w-]{2,4}$').hasMatch(value)) {
                              return 'Invalid email';
                            }
                            return null;
                          },
                        ),
                      ),

                      if (rules.isAsked('date_of_birth')) ...[
                        SizedBox(height: fieldGap),
                        // Date of Birth
                        Center(
                          child: SizedBox(
                            width: fieldWidth,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                _fieldLabel(rules.label('date_of_birth'), rules.ruleFor('date_of_birth'), labelSize),
                                SizedBox(height: isTablet ? 10 : 8),
                                GestureDetector(
                                  onTap: _pickDateOfBirth,
                                  child: AbsorbPointer(
                                    child: SizedBox(
                                      height: fieldHeight,
                                      child: TextFormField(
                                        controller: _dobController,
                                        style: TextStyle(
                                          fontFamily: 'Poppins',
                                          fontSize: inputSize,
                                          fontWeight: FontWeight.w400,
                                          color: const Color(0xFF333333),
                                        ),
                                        decoration: InputDecoration(
                                          hintText: 'DD/MM/YYYY',
                                          hintStyle: TextStyle(
                                            fontFamily: 'Poppins',
                                            fontSize: hintSize,
                                            fontWeight: FontWeight.w400,
                                            color: _hintColor,
                                          ),
                                          filled: true,
                                          fillColor: Colors.white,
                                          border: OutlineInputBorder(
                                            borderRadius: BorderRadius.circular(fieldRadius),
                                            borderSide: BorderSide.none,
                                          ),
                                          enabledBorder: OutlineInputBorder(
                                            borderRadius: BorderRadius.circular(fieldRadius),
                                            borderSide: BorderSide.none,
                                          ),
                                          focusedBorder: OutlineInputBorder(
                                            borderRadius: BorderRadius.circular(fieldRadius),
                                            borderSide: BorderSide.none,
                                          ),
                                          contentPadding: EdgeInsets.symmetric(
                                            horizontal: isTablet ? 22 : 16,
                                            vertical: isTablet ? 18 : 14,
                                          ),
                                          suffixIcon: Padding(
                                            padding: EdgeInsets.only(right: isTablet ? 24 : 12),
                                            child: Icon(
                                              Icons.calendar_today_outlined,
                                              color: _hintColor,
                                              size: isTablet ? 20 : 18,
                                            ),
                                          ),
                                          suffixIconConstraints: BoxConstraints(
                                            minHeight: isTablet ? 20 : 18,
                                            minWidth: isTablet ? 20 : 18,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],

                      if (rules.isAsked('gender')) ...[
                        SizedBox(height: fieldGap),
                        // Gender
                        Center(
                          child: _buildGenderSelector(
                            isTablet: isTablet,
                            fieldWidth: fieldWidth,
                            fieldHeight: fieldHeight,
                            labelSize: labelSize,
                            inputSize: inputSize,
                            hintSize: hintSize,
                            fieldRadius: fieldRadius,
                            label: rules.label('gender'),
                            rule: rules.ruleFor('gender'),
                          ),
                        ),
                      ],

                      if (rules.isAsked('address')) ...[
                        SizedBox(height: fieldGap),
                        // Address (tap to open map picker)
                        Center(
                          child: GestureDetector(
                            onTap: _openMapPicker,
                            child: SizedBox(
                              width: fieldWidth,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  _fieldLabel(rules.label('address'), rules.ruleFor('address'), labelSize),
                                  SizedBox(height: isTablet ? 10 : 8),
                                  Container(
                                    height: fieldHeight,
                                    padding: EdgeInsets.symmetric(
                                      horizontal: isTablet ? 16 : 12,
                                    ),
                                    decoration: BoxDecoration(
                                      color: Colors.white,
                                      borderRadius: BorderRadius.circular(fieldRadius),
                                      border: Border.all(
                                        color: const Color(0xFFE0E0E0),
                                      ),
                                    ),
                                    child: Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            _addressController.text.isEmpty
                                                ? 'Tap to pick your address'
                                                : _addressController.text,
                                            style: TextStyle(
                                              fontFamily: 'Poppins',
                                              fontSize: inputSize,
                                              color: _addressController.text.isEmpty
                                                  ? _hintColor
                                                  : Colors.black87,
                                            ),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                        Icon(
                                          Icons.location_on_outlined,
                                          size: isTablet ? 22 : 18,
                                          color: const Color(0xFF0000C8),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],

                      if (rules.isAsked('ug_college')) ...[
                        SizedBox(height: fieldGap),
                        // UG College
                        Center(
                          child: _buildTextField(
                            label: rules.label('ug_college'),
                            rule: rules.ruleFor('ug_college'),
                            hint: 'Enter your UG college',
                            controller: _ugCollegeController,
                            isTablet: isTablet,
                            fieldWidth: fieldWidth,
                            fieldHeight: fieldHeight,
                            labelSize: labelSize,
                            inputSize: inputSize,
                            hintSize: hintSize,
                            fieldRadius: fieldRadius,
                            validator: _ruleValidator(rules.ruleFor('ug_college')),
                          ),
                        ),
                      ],

                      if (rules.isAsked('pg_college')) ...[
                        SizedBox(height: fieldGap),
                        // PG College
                        Center(
                          child: _buildTextField(
                            label: rules.label('pg_college'),
                            rule: rules.ruleFor('pg_college'),
                            hint: 'Enter your PG college',
                            controller: _pgCollegeController,
                            isTablet: isTablet,
                            fieldWidth: fieldWidth,
                            fieldHeight: fieldHeight,
                            labelSize: labelSize,
                            inputSize: inputSize,
                            hintSize: hintSize,
                            fieldRadius: fieldRadius,
                            validator: _ruleValidator(rules.ruleFor('pg_college')),
                          ),
                        ),
                      ],

                      if (rules.isAsked('affiliated_organisation')) ...[
                        SizedBox(height: fieldGap),
                        // Current Affiliated Organisation
                        Center(
                          child: _buildTextField(
                            label: rules.label('affiliated_organisation'),
                            rule: rules.ruleFor('affiliated_organisation'),
                            hint: 'Enter your organisation',
                            controller: _organisationController,
                            isTablet: isTablet,
                            fieldWidth: fieldWidth,
                            fieldHeight: fieldHeight,
                            labelSize: labelSize,
                            inputSize: inputSize,
                            hintSize: hintSize,
                            fieldRadius: fieldRadius,
                            validator: _ruleValidator(rules.ruleFor('affiliated_organisation')),
                          ),
                        ),
                      ],

                      if (rules.isAsked('current_designation')) ...[
                        SizedBox(height: fieldGap),
                        // Current Designation
                        Center(
                          child: _buildTextField(
                            label: rules.label('current_designation'),
                            rule: rules.ruleFor('current_designation'),
                            hint: 'Enter your designation',
                            controller: _designationController,
                            isTablet: isTablet,
                            fieldWidth: fieldWidth,
                            fieldHeight: fieldHeight,
                            labelSize: labelSize,
                            inputSize: inputSize,
                            hintSize: hintSize,
                            fieldRadius: fieldRadius,
                            validator: _ruleValidator(rules.ruleFor('current_designation')),
                          ),
                        ),
                      ],

                      SizedBox(height: isTablet ? 40 : 32),

                      // Sign Up Button
                      Center(
                        child: SizedBox(
                          width: submitBtnWidth,
                          height: submitBtnHeight,
                          child: ElevatedButton(
                            onPressed: _isLoading ? null : _submitData,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF00C2FF),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(submitBtnRadius),
                              ),
                              elevation: 0,
                              padding: EdgeInsets.zero,
                              alignment: Alignment.center,
                            ),
                            child: _isLoading
                                ? SizedBox(
                                    width: isTablet ? 28 : 24,
                                    height: isTablet ? 28 : 24,
                                    child: const CircularProgressIndicator(
                                      strokeWidth: 2,
                                      valueColor: AlwaysStoppedAnimation<Color>(Color(0xFF0000D1)),
                                    ),
                                  )
                                : Text(
                                    'Sign Up',
                                    style: TextStyle(
                                      fontFamily: 'Poppins',
                                      fontSize: submitBtnFontSize,
                                      fontWeight: FontWeight.w600,
                                      height: 1.0,
                                      color: const Color(0xFF0000D1),
                                    ),
                                  ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ),
    );
  }
}
