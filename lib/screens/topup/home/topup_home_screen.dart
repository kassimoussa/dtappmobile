// lib/screens/topup/topup_home_screen.dart
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:dtservices/widgets/dt_button.dart';
import 'package:dtservices/widgets/glass_app_bar.dart';
import 'package:provider/provider.dart';

import '../../../constants/app_theme.dart';
import '../../../utils/responsive_size.dart';
import '../../../models/topup_balance.dart';
import '../../../exceptions/topup_exception.dart';
import '../../../providers/topup_provider.dart';
import '../../../providers/balance_provider.dart';
import '../../../routes/custom_route_transitions.dart';
import '../../../services/fixed_line_pin_service.dart';
import '../packages/topup_package_screen.dart';
import '../subscription/topup_subscription_screen.dart';
import '../recharge/topup_recharge_screen.dart';
import '../../../generated/l10n/app_localizations.dart';

class TopUpHomeScreen extends StatefulWidget {
  const TopUpHomeScreen({super.key});

  @override
  State<TopUpHomeScreen> createState() => _TopUpHomeScreenState();
}

class _TopUpHomeScreenState extends State<TopUpHomeScreen> {
  final TextEditingController _fixedNumberController = TextEditingController();
  final TextEditingController _pinController = TextEditingController();
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();

  /// Saisie refusée par le serveur. Il ne dit pas si c'est le numéro ou le PIN
  /// qui est faux : les deux champs passent en rouge.
  String? _credentialsError;

  /// Vérification impossible sans que la saisie soit en cause (panne, trop de
  /// demandes) : affiché à part, aucun champ en rouge.
  String? _serviceError;

  /// Secondes restantes avant de pouvoir réessayer (verrou anti brute-force).
  int _lockSeconds = 0;
  Timer? _lockTimer;

  /// Garde contre le double envoi : chaque essai raté consomme une tentative.
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    // Initialiser le provider TopUp, puis préremplir la dernière ligne utilisée
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final provider = context.read<TopUpProvider>();
      await provider.initialize();
      if (!mounted) return;
      final saved = provider.savedFixedNumber;
      if (saved != null && _fixedNumberController.text.isEmpty) {
        _fixedNumberController.text = saved;
      }
    });
  }

  @override
  void dispose() {
    _lockTimer?.cancel();
    _fixedNumberController.dispose();
    _pinController.dispose();
    super.dispose();
  }

  void _showSuspendedDialog(TopUpProvider provider) {
    if (provider.numberStatus == null) return;
    final l10n = AppLocalizations.of(context)!;

    final status = provider.numberStatus!['status'];
    final description = provider.numberStatus!['description'] ?? '';
    final rawDescription = status?['raw_description'] ?? description;

    showDialog(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          title: Row(
            children: [
              const Icon(Icons.warning_amber, color: Colors.orange, size: 24),
              SizedBox(width: ResponsiveSize.getWidth(8)),
              Text(
                l10n.numberSuspended,
                style: TextStyle(
                  fontSize: ResponsiveSize.getFontSize(18),
                  fontWeight: FontWeight.bold,
                  color: Colors.orange,
                ),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                rawDescription.isNotEmpty
                    ? rawDescription
                    : l10n.numberSuspendedInfo,
                style: TextStyle(fontSize: ResponsiveSize.getFontSize(16)),
              ),
              SizedBox(height: ResponsiveSize.getHeight(16)),
              Container(
                padding: EdgeInsets.all(ResponsiveSize.getWidth(12)),
                decoration: BoxDecoration(
                  color: Colors.orange.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(
                    ResponsiveSize.getWidth(8),
                  ),
                  border: Border.all(color: Colors.orange.withValues(alpha: 0.3)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.info_outline, color: Colors.orange, size: 20),
                    SizedBox(width: ResponsiveSize.getWidth(8)),
                    Expanded(
                      child: Text(
                        l10n.balancesConsultableOnly,
                        style: TextStyle(
                          fontSize: ResponsiveSize.getFontSize(14),
                          color: Colors.orange[800],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(
                l10n.understood,
                style: TextStyle(
                  fontSize: ResponsiveSize.getFontSize(16),
                  fontWeight: FontWeight.bold,
                  color: AppTheme.dtBlue,
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Future<void> _consultBalances() async {
    if (_submitting || _lockSeconds > 0) return;
    // Avant la validation : un champ ne peut pas porter à la fois l'erreur du
    // serveur et la sienne.
    _clearServerError();
    if (!_formKey.currentState!.validate()) return;

    final topUpProvider = context.read<TopUpProvider>();
    final l10n = AppLocalizations.of(context)!;
    final number = _fixedNumberController.text.trim();
    final pin = _pinController.text;

    setState(() => _submitting = true);

    final result = await topUpProvider.signIn(fixedNumber: number, pin: pin);

    // Le PIN ne reste jamais dans le champ, que l'essai réussisse ou non.
    _pinController.clear();
    if (!mounted) return;

    setState(() {
      _submitting = false;
      switch (result.status) {
        case FixedLinePinStatus.verified:
        case FixedLinePinStatus.sessionExpired:
          // Succès : les soldes s'affichent. Session expirée : l'app a déjà
          // renvoyé vers la connexion, rien à dire ici.
          break;
        case FixedLinePinStatus.wrongPin:
          _credentialsError = l10n.fixedLinePinWrong;
        case FixedLinePinStatus.invalidFormat:
          _credentialsError = l10n.fixedLinePinInvalid;
        case FixedLinePinStatus.locked:
          if (result.retryAfterSeconds != null) {
            _startLockCountdown(result.retryAfterSeconds!);
          } else {
            _serviceError = l10n.fixedLinePinLockedLater;
          }
        case FixedLinePinStatus.tooManyRequests:
          _serviceError = l10n.fixedLinePinTooManyRequests;
        case FixedLinePinStatus.unavailable:
          _serviceError = l10n.fixedLinePinUnavailable;
      }
    });
  }

  /// Bloque le bouton et affiche un décompte jusqu'à la fin du verrou.
  void _startLockCountdown(int seconds) {
    _lockTimer?.cancel();
    _lockSeconds = seconds;
    _lockTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      setState(() {
        _lockSeconds--;
        if (_lockSeconds <= 0) {
          _lockSeconds = 0;
          timer.cancel();
        }
      });
    });
  }

  String _formatCountdown(int seconds) {
    final minutes = seconds ~/ 60;
    final rest = (seconds % 60).toString().padLeft(2, '0');
    return '$minutes:$rest';
  }

  String? _validatePin(String? value) {
    final l10n = AppLocalizations.of(context)!;
    if (value == null || value.isEmpty) {
      return l10n.fixedLinePinRequired;
    }
    if (!FixedLinePinService.isValidPinFormat(value)) {
      return l10n.fixedLinePinFormatError;
    }
    return null;
  }

  String? _validateFixedNumber(String? value) {
    final l10n = AppLocalizations.of(context)!;
    if (value == null || value.trim().isEmpty) {
      return l10n.fixedNumberRequired;
    }

    if (!TopUpValidator.isValidFixed(value.trim())) {
      return l10n.fixedNumberFormatError;
    }

    return null;
  }

  Future<void> _disconnectTopUp() async {
    final l10n = AppLocalizations.of(context)!;
    final topUpProvider = context.read<TopUpProvider>();

    final confirmed = await showDialog<bool>(
      context: context,
      builder:
          (context) => AlertDialog(
            title: Text(l10n.logout),
            content: Text(l10n.logoutConfirmMessage(topUpProvider.fixedNumber!)),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(l10n.cancel),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context, true),
                style: TextButton.styleFrom(foregroundColor: Colors.red),
                child: Text(l10n.logoutAction),
              ),
            ],
          ),
    );

    if (confirmed == true) {
      await topUpProvider.endSession();
      _fixedNumberController.clear();
      _pinController.clear();
    }
  }

  @override
  Widget build(BuildContext context) {
    ResponsiveSize.init(context);
    final l10n = AppLocalizations.of(context)!;
    final topUpProvider = context.watch<TopUpProvider>();

    return Scaffold(
      backgroundColor: AppTheme.backgroundGrey,
      body: Stack(
        children: [
          Positioned(
            top: -100,
            left: -100,
            right: -100,
            child: Container(
              height: 350,
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: [
                    AppTheme.dtBlueO08,
                    Colors.transparent,
                  ],
                  radius: 0.8,
                ),
              ),
            ),
          ),
          SafeArea(
            child: Column(
              children: [
                GlassAppBar(title: l10n.myLineTitle, showBack: false, actions: [if (topUpProvider.hasActiveSession) GlassAppBarAction(icon: Icons.logout_rounded, onTap: _disconnectTopUp)]),
                Expanded(
                  child: SingleChildScrollView(
                    padding: EdgeInsets.all(ResponsiveSize.getWidth(AppTheme.spacingM)),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
              // Afficher les inputs seulement s'il n'y a pas de session active
              if (!topUpProvider.hasActiveSession) ...[
                SizedBox(height: ResponsiveSize.getHeight(AppTheme.spacingM)),
                _buildInputForm(topUpProvider),
                SizedBox(height: ResponsiveSize.getHeight(AppTheme.spacingM)),
              ],

              // États de chargement et d'erreur
              if (topUpProvider.isLoading) _buildLoadingState(),
              if (topUpProvider.errorMessage != null) _buildErrorState(topUpProvider),

              // Résultats (toujours affichés s'ils existent)
              if (topUpProvider.hasActiveSession &&
                  topUpProvider.balanceResponse != null) ...[
                _buildBalanceSummary(topUpProvider),
                SizedBox(height: ResponsiveSize.getHeight(AppTheme.spacingL)),
                _buildActionButtons(topUpProvider),
              ],
                    ],
                  ),
                ),
              ),
            ],
          ),
          ),
        ],
      ),
    );
  }


  Widget _buildInputForm(TopUpProvider provider) {
    final l10n = AppLocalizations.of(context)!;
    final notice =
        _lockSeconds > 0
            ? l10n.fixedLinePinLocked(_formatCountdown(_lockSeconds))
            : _serviceError;
    return Padding(
      padding: EdgeInsets.all(ResponsiveSize.getWidth(AppTheme.spacingM)),
      child: Card(
        elevation: 2,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(
            ResponsiveSize.getWidth(AppTheme.radiusM),
          ),
        ),
        child: Padding(
          padding: EdgeInsets.all(ResponsiveSize.getWidth(AppTheme.spacingM)),
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.checkFixedLine,
                  style: TextStyle(
                    fontSize: ResponsiveSize.getFontSize(18),
                    fontWeight: FontWeight.bold,
                    color: AppTheme.dtBlue,
                  ),
                ),
                SizedBox(height: ResponsiveSize.getHeight(AppTheme.spacingXS)),
                Text(
                  l10n.enterFixedNumberInfo,
                  style: TextStyle(
                    fontSize: ResponsiveSize.getFontSize(14),
                    color: AppTheme.textSecondary,
                  ),
                ),
                SizedBox(height: ResponsiveSize.getHeight(AppTheme.spacingL)),
                TextFormField(
                  controller: _fixedNumberController,
                  keyboardType: TextInputType.phone,
                  textInputAction: TextInputAction.next,
                  validator: _validateFixedNumber,
                  onChanged: (_) => _clearServerError(),
                  decoration: InputDecoration(
                    labelText: l10n.fixedLineNumberKey,
                    hintText: l10n.fixedLineNumberHint,
                    prefixIcon: const Icon(Icons.phone, color: AppTheme.dtBlue),
                    errorMaxLines: 3,
                    // Rouge sans texte : le message est sous le champ PIN.
                    error:
                        _credentialsError != null
                            ? const SizedBox.shrink()
                            : null,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(
                        ResponsiveSize.getWidth(AppTheme.radiusS),
                      ),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(
                        ResponsiveSize.getWidth(AppTheme.radiusS),
                      ),
                      borderSide: const BorderSide(color: AppTheme.dtBlue, width: 2),
                    ),
                  ),
                ),
                SizedBox(height: ResponsiveSize.getHeight(AppTheme.spacingM)),
                TextFormField(
                  controller: _pinController,
                  obscureText: true,
                  keyboardType: TextInputType.number,
                  textInputAction: TextInputAction.done,
                  // Un PIN ne se mémorise, ne se suggère et ne se colle pas.
                  enableSuggestions: false,
                  autocorrect: false,
                  enableInteractiveSelection: false,
                  inputFormatters: [
                    FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(12),
                  ],
                  validator: _validatePin,
                  onChanged: (_) => _clearServerError(),
                  onFieldSubmitted: (_) => _consultBalances(),
                  decoration: InputDecoration(
                    labelText: l10n.fixedLinePinLabel,
                    prefixIcon: const Icon(Icons.lock, color: AppTheme.dtBlue),
                    // Aide « PIN oublié » dans une bulle, à la demande : elle ne
                    // surcharge pas le formulaire pour qui connaît son PIN.
                    suffixIcon: Tooltip(
                      message: l10n.fixedLinePinForgot,
                      triggerMode: TooltipTriggerMode.tap,
                      preferBelow: false,
                      showDuration: const Duration(seconds: 6),
                      margin: EdgeInsets.symmetric(
                        horizontal: ResponsiveSize.getWidth(AppTheme.spacingL),
                      ),
                      padding: EdgeInsets.all(ResponsiveSize.getWidth(12)),
                      decoration: BoxDecoration(
                        color: AppTheme.dtBlue,
                        borderRadius: BorderRadius.circular(
                          ResponsiveSize.getWidth(AppTheme.radiusS),
                        ),
                      ),
                      textStyle: TextStyle(
                        color: Colors.white,
                        fontSize: ResponsiveSize.getFontSize(13),
                        height: 1.3,
                      ),
                      // C'est le Tooltip qui reçoit le toucher (et programme la
                      // disparition de la bulle) : pas de bouton à l'intérieur.
                      child: const Padding(
                        padding: EdgeInsets.all(12),
                        child: Icon(
                          Icons.info_outline,
                          color: AppTheme.dtBlue,
                        ),
                      ),
                    ),
                    errorText: _credentialsError,
                    errorMaxLines: 3,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(
                        ResponsiveSize.getWidth(AppTheme.radiusS),
                      ),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(
                        ResponsiveSize.getWidth(AppTheme.radiusS),
                      ),
                      borderSide: const BorderSide(color: AppTheme.dtBlue, width: 2),
                    ),
                  ),
                ),
                if (notice != null) _buildNotice(notice),
                SizedBox(height: ResponsiveSize.getHeight(AppTheme.spacingL)),
                DtButton.primary(
                  label: l10n.consult,
                  loading: provider.isLoading || _submitting,
                  onPressed: _lockSeconds > 0 ? null : _consultBalances,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Efface le message du serveur dès que l'utilisateur corrige sa saisie.
  void _clearServerError() {
    if (_credentialsError == null && _serviceError == null) return;
    setState(() {
      _credentialsError = null;
      _serviceError = null;
    });
  }

  /// Panne, blocage ou trop de demandes : ce n'est pas une faute de saisie.
  Widget _buildNotice(String message) {
    return Container(
      width: double.infinity,
      margin: EdgeInsets.only(top: ResponsiveSize.getHeight(AppTheme.spacingM)),
      padding: EdgeInsets.all(ResponsiveSize.getWidth(12)),
      decoration: BoxDecoration(
        color: Colors.orange.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(
          ResponsiveSize.getWidth(AppTheme.radiusS),
        ),
        border: Border.all(color: Colors.orange.withValues(alpha: 0.3)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.warning_amber_rounded,
            color: Colors.orange.shade800,
            size: 20,
          ),
          SizedBox(width: ResponsiveSize.getWidth(8)),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                fontSize: ResponsiveSize.getFontSize(13),
                color: Colors.orange.shade900,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLoadingState() {
    final l10n = AppLocalizations.of(context)!;
    return Center(
      child: Column(
        children: [
          const CircularProgressIndicator(
            valueColor: AlwaysStoppedAnimation<Color>(AppTheme.dtBlue),
          ),
          SizedBox(height: ResponsiveSize.getHeight(AppTheme.spacingS)),
          Text(
            l10n.consultingInProgress,
            style: TextStyle(
              fontSize: ResponsiveSize.getFontSize(14),
              color: AppTheme.textSecondary,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorState(TopUpProvider provider) {
    final l10n = AppLocalizations.of(context)!;
    return Card(
      elevation: 2,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(
          ResponsiveSize.getWidth(AppTheme.radiusM),
        ),
      ),
      child: Padding(
        padding: EdgeInsets.all(ResponsiveSize.getWidth(AppTheme.spacingM)),
        child: Column(
          children: [
            Icon(
              Icons.error_outline,
              size: ResponsiveSize.getFontSize(48),
              color: Colors.red,
            ),
            SizedBox(height: ResponsiveSize.getHeight(AppTheme.spacingS)),
            Text(
              l10n.error,
              style: TextStyle(
                fontSize: ResponsiveSize.getFontSize(18),
                fontWeight: FontWeight.bold,
                color: Colors.red,
              ),
            ),
            SizedBox(height: ResponsiveSize.getHeight(AppTheme.spacingXS)),
            Text(
              provider.errorMessage!,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: ResponsiveSize.getFontSize(14),
                color: AppTheme.textSecondary,
              ),
            ),
            SizedBox(height: ResponsiveSize.getHeight(AppTheme.spacingM)),
            ElevatedButton.icon(
              onPressed: () => provider.refreshBalances(),
              icon: const Icon(Icons.refresh),
              label: Text(l10n.retry),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.dtBlue,
                foregroundColor: Colors.white,
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _getDataDisplay(TopUpProvider provider) {
    final response = provider.balanceResponse!;
    // Si données illimitées, afficher simplement "Illimité"
    if (provider.hasUnlimitedData) {
      return 'Illimité';
    }
    return response.summary.dataTotalFormatted;
  }

  Widget _buildBalanceSummary(TopUpProvider provider) {
    final l10n = AppLocalizations.of(context)!;
    final response = provider.balanceResponse!;

    return Card(
      elevation: 3,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(
          ResponsiveSize.getWidth(AppTheme.radiusM),
        ),
      ),
      child: Padding(
        padding: EdgeInsets.all(ResponsiveSize.getWidth(AppTheme.spacingM)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.account_balance_wallet,
                  color: AppTheme.dtBlue,
                  size: ResponsiveSize.getFontSize(24),
                ),
                SizedBox(width: ResponsiveSize.getWidth(AppTheme.spacingS)),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l10n.fixedBalances,
                        style: TextStyle(
                          fontSize: ResponsiveSize.getFontSize(18),
                          fontWeight: FontWeight.bold,
                          color: AppTheme.dtBlue,
                        ),
                      ),
                      Text(
                        l10n.fixedLineNumberFormat(provider.fixedNumber ?? ''),
                        style: TextStyle(
                          fontSize: ResponsiveSize.getFontSize(12),
                          color: AppTheme.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            SizedBox(height: ResponsiveSize.getHeight(AppTheme.spacingL)),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                _buildSummaryItem(
                  l10n.money,
                  response.summary.moneyTotalCompact,
                  Icons.monetization_on,
                  Colors.green,
                ),
                _buildSummaryItem(
                  l10n.dataType,
                  _getDataDisplay(provider),
                  Icons.data_usage,
                  AppTheme.dtBlue,
                ),
                _buildSummaryItem(
                  l10n.voiceType,
                  response.summary.voiceTotalHoursMinutes,
                  Icons.phone,
                  Colors.orange,
                ),
              ],
            ),
            // Expiration en pied de carte, rattachée aux données
            ..._buildExpirationFooter(provider),
          ],
        ),
      ),
    );
  }

  /// Pied de carte « Expire le … » — liste vide si aucune date disponible
  List<Widget> _buildExpirationFooter(TopUpProvider provider) {
    final row = _buildExpirationInfo(provider);
    if (row == null) return const [];
    return [
      SizedBox(height: ResponsiveSize.getHeight(AppTheme.spacingM)),
      Divider(height: 1, color: Colors.grey[200]),
      SizedBox(height: ResponsiveSize.getHeight(AppTheme.spacingS)),
      Center(child: row),
    ];
  }

  Widget _buildSummaryItem(
    String label,
    String value,
    IconData icon,
    Color color,
  ) {
    return Column(
      children: [
        Container(
          padding: EdgeInsets.all(ResponsiveSize.getWidth(AppTheme.spacingM)),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.1),
            shape: BoxShape.circle,
          ),
          child: Icon(icon, color: color, size: ResponsiveSize.getFontSize(24)),
        ),
        SizedBox(height: ResponsiveSize.getHeight(AppTheme.spacingS)),
        Text(
          value,
          style: TextStyle(
            fontSize: ResponsiveSize.getFontSize(14),
            fontWeight: FontWeight.bold,
            color: color,
          ),
        ),
        Text(
          label,
          style: TextStyle(
            fontSize: ResponsiveSize.getFontSize(12),
            color: AppTheme.textSecondary,
          ),
        ),
      ],
    );
  }

  Widget? _buildExpirationInfo(TopUpProvider provider) {
    final response = provider.balanceResponse!;

    // Chercher les données prépayées (type data)
    TopUpBalance? dataBalance;
    try {
      dataBalance = response.balances.firstWhere(
        (balance) => balance.isDataType,
      );
    } catch (e) {
      // Si aucune donnée trouvée, prendre le premier balance disponible
      dataBalance =
          response.balances.isNotEmpty ? response.balances.first : null;
    }

    if (dataBalance == null || dataBalance.expireDateFormatted.isEmpty) {
      return null;
    }

    // Vérifier si la date est expirée
    final isExpired = dataBalance.isExpired;
    final isExpiringSoon = dataBalance.isExpiringSoon;

    Color textColor = Colors.grey[600]!;
    Color? backgroundColor;

    if (isExpired) {
      textColor = Colors.red[700]!;
      backgroundColor = Colors.red[50];
    } else if (isExpiringSoon) {
      textColor = Colors.orange[700]!;
      backgroundColor = Colors.orange[50];
    }

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: ResponsiveSize.getWidth(8),
        vertical: ResponsiveSize.getHeight(4),
      ),
      decoration:
          backgroundColor != null
              ? BoxDecoration(
                color: backgroundColor,
                borderRadius: BorderRadius.circular(ResponsiveSize.getWidth(4)),
                border: Border.all(color: textColor.withValues(alpha: 0.3), width: 1),
              )
              : null,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (isExpired) ...[
            Icon(Icons.warning_amber, color: textColor, size: 14),
            SizedBox(width: ResponsiveSize.getWidth(4)),
          ] else if (isExpiringSoon) ...[
            Icon(Icons.schedule, color: textColor, size: 14),
            SizedBox(width: ResponsiveSize.getWidth(4)),
          ],
          Text(
            isExpired
                ? AppLocalizations.of(context)!.expiredOn(dataBalance.expireDateFormatted)
                : AppLocalizations.of(context)!.expiresOn(dataBalance.expireDateFormatted),
            style: TextStyle(
              color: textColor,
              fontSize: ResponsiveSize.getFontSize(12),
              fontWeight:
                  isExpired || isExpiringSoon
                      ? FontWeight.w600
                      : FontWeight.normal,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActionButtons(TopUpProvider topUpProvider) {
    // Utiliser le BalanceProvider pour le solde mobile
    final balanceProvider = context.read<BalanceProvider>();
    final mobileSolde = balanceProvider.solde;
    final l10n = AppLocalizations.of(context)!;

    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: ResponsiveSize.getWidth(AppTheme.spacingM),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.quickActions,
            style: TextStyle(
              fontSize: ResponsiveSize.getFontSize(18),
              fontWeight: FontWeight.bold,
              color: AppTheme.dtBlue,
            ),
          ),
          SizedBox(height: ResponsiveSize.getHeight(AppTheme.spacingL)),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildActionButton(
                icon: Icons.subscriptions,
                label: l10n.buySubscriptionBtn,
                onTap: () {
                  if (topUpProvider.isNumberSuspended) {
                    _showSuspendedDialog(topUpProvider);
                  } else {
                    Navigator.push(
                      context,
                      CustomRouteTransitions.slideRightRoute(
                        page: TopUpSubscriptionScreen(
                          fixedNumber: topUpProvider.fixedNumber!,
                          mobileNumber: topUpProvider.mobileNumber!,
                          soldeActuel: mobileSolde,
                        ),
                      ),
                    );
                  }
                },
              ),
              SizedBox(width: ResponsiveSize.getWidth(12)),
              _buildActionButton(
                icon: Icons.shopping_cart,
                label: l10n.buyPackagesBtn,
                onTap: () {
                  if (topUpProvider.isNumberSuspended) {
                    _showSuspendedDialog(topUpProvider);
                  } else {
                    Navigator.push(
                      context,
                      CustomRouteTransitions.slideRightRoute(
                        page: TopUpPackageScreen(
                          fixedNumber: topUpProvider.fixedNumber!,
                          mobileNumber: topUpProvider.mobileNumber!,
                          soldeActuel: mobileSolde,
                          hasUnlimitedData: topUpProvider.hasUnlimitedData,
                        ),
                      ),
                    );
                  }
                },
              ),
              SizedBox(width: ResponsiveSize.getWidth(12)),
              _buildActionButton(
                icon: Icons.account_balance_wallet,
                label: l10n.rechargeAccountBtn,
                onTap: () {
                  if (topUpProvider.isNumberSuspended) {
                    _showSuspendedDialog(topUpProvider);
                  } else {
                    Navigator.push(
                      context,
                      CustomRouteTransitions.slideRightRoute(
                        page: TopUpRechargeScreen(
                          fixedNumber: topUpProvider.fixedNumber!,
                          mobileNumber: topUpProvider.mobileNumber!,
                          soldeActuel: mobileSolde,
                        ),
                      ),
                    );
                  }
                },
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildActionButton({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: EdgeInsets.all(ResponsiveSize.getWidth(12)),
              decoration: AppTheme.cardDecoration.copyWith(
                borderRadius: BorderRadius.circular(16),
              ),
              child: Icon(
                icon,
                color: AppTheme.dtBlueDark,
                size: ResponsiveSize.getFontSize(24),
              ),
            ),
            SizedBox(height: ResponsiveSize.getHeight(6)),
            Text(
              label,
              textAlign: TextAlign.center,
              maxLines: 2,
              style: TextStyle(
                fontFamily: 'Inter',
                fontSize: ResponsiveSize.getFontSize(12),
                fontWeight: FontWeight.w600,
                color: AppTheme.textPrimary,
                height: 1.2,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
