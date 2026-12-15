// lib/screens/achat_forfait/forfait_success_screen.dart
import 'package:dtservices/constants/app_theme.dart';
import 'package:dtservices/widgets/glass_app_bar.dart';
import 'package:dtservices/extensions/color_extensions.dart';
import 'package:dtservices/models/forfait.dart';
import 'package:dtservices/routes/custom_route_transitions.dart';
import 'package:dtservices/screens/core/main_screen.dart';
import 'package:dtservices/utils/receipt.dart';
import 'package:dtservices/utils/responsive_size.dart';
import 'package:dtservices/widgets/dt_button.dart';
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'dart:async';
import '../../generated/l10n/app_localizations.dart';
import '../../utils/validity_translator.dart';

class ForfaitSuccessScreen extends StatefulWidget {
  final Forfait forfait;
  final String phoneNumber;
  final double ancienSolde;

  /// Nom du destinataire montré sur l'écran de confirmation, s'il y en avait
  /// un : il a sa ligne ici et dans le reçu.
  final String? recipientName;

  const ForfaitSuccessScreen({
    super.key,
    required this.forfait,
    required this.phoneNumber,
    required this.ancienSolde,
    this.recipientName,
  });

  /// Reçu à partager. Pas de solde : le reçu se montre à quelqu'un d'autre.
  static Receipt receiptFor(
    AppLocalizations l10n, {
    required Forfait forfait,
    required String phoneNumber,
    String? recipientName,
    required DateTime at,
  }) {
    return Receipt(
      title: l10n.receiptPurchaseTitle,
      lines: [
        (label: l10n.packageLabel, value: forfait.nom),
        (label: l10n.recipientLabel, value: '+253 $phoneNumber'),
        if (recipientName != null)
          (label: l10n.recipientNameLabel, value: recipientName),
        (label: l10n.priceLabel, value: '${forfait.prix} DJF'),
        if (forfait.data != null)
          (label: l10n.internetLabel, value: forfait.data!),
        (
          label: l10n.validityLabel,
          value: translateValidity(forfait.validite, l10n),
        ),
        (
          label: l10n.dateKey,
          value: DateFormat('dd/MM/yyyy HH:mm').format(at),
        ),
      ],
    );
  }

  @override
  State<ForfaitSuccessScreen> createState() => _ForfaitSuccessScreenState();
}

class _ForfaitSuccessScreenState extends State<ForfaitSuccessScreen>
    with SingleTickerProviderStateMixin {
  late Timer _redirectTimer;
  int _remainingSeconds = 5;
  bool _redirectPaused = false;
  // Heure de l'achat, figée pour que le reçu ne porte pas l'heure du partage.
  final DateTime _purchasedAt = DateTime.now();
  late AnimationController _animationController;
  late Animation<double> _scaleAnimation;

  late Animation<double> _fadeAnimation;

  @override
  void initState() {
    super.initState();
    _setupAnimations();
    _startRedirectTimer();
  }

  void _setupAnimations() {
    _animationController = AnimationController(
      duration: const Duration(milliseconds: 1200),
      vsync: this,
    );

    _scaleAnimation = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(
        parent: _animationController,
        curve: const Interval(0.0, 0.6, curve: Curves.elasticOut),
      ),
    );



    _fadeAnimation = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(
        parent: _animationController,
        curve: const Interval(0.5, 1.0, curve: Curves.easeIn),
      ),
    );

    _animationController.forward();
  }

  void _startRedirectTimer() {
    _redirectTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (mounted) {
        setState(() {
          if (_remainingSeconds > 1) {
            _remainingSeconds--;
          } else {
            _redirectTimer.cancel();
            _redirectToHome();
          }
        });
      }
    });
  }

  @override
  void dispose() {
    _redirectTimer.cancel();
    _animationController.dispose();
    super.dispose();
  }

  /// Partage le reçu. L'utilisateur est en train d'agir : on arrête le retour
  /// automatique à l'accueil, qui lui retirerait l'écran pendant le partage.
  void _shareReceipt(BuildContext buttonContext, AppLocalizations l10n) {
    _redirectTimer.cancel();
    setState(() => _redirectPaused = true);

    ForfaitSuccessScreen.receiptFor(
      l10n,
      forfait: widget.forfait,
      phoneNumber: widget.phoneNumber,
      recipientName: widget.recipientName,
      at: _purchasedAt,
    ).share(buttonContext);
  }

  void _redirectToHome() {
    Navigator.pushAndRemoveUntil(
      context,
      CustomRouteTransitions.fadeRoute(page: const MainScreen()),
      (route) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    ResponsiveSize.init(context);
    final nouveauSolde = widget.ancienSolde - widget.forfait.prix;
    final l10n = AppLocalizations.of(context)!;

    return PopScope(
      canPop: false,
      child: Scaffold(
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
                  GlassAppBar(title: l10n.purchaseSuccessTitle, showBack: false),
                  Expanded(
                    child: AnimatedBuilder(
                      animation: _animationController,
                      builder: (context, child) {
                        return SingleChildScrollView(
                          padding: EdgeInsets.all(ResponsiveSize.getWidth(AppTheme.spacingL)),
                          child: Column(
                            children: [
                              SizedBox(height: ResponsiveSize.getHeight(20)),
                              ScaleTransition(
                                scale: _scaleAnimation,
                                child: Container(
                                  padding: EdgeInsets.all(ResponsiveSize.getWidth(AppTheme.spacingL)),
                                  decoration: BoxDecoration(
                                    color: AppTheme.dtBlueO10,
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: AppTheme.dtBlueO30,
                                      width: 2,
                                    ),
                                    boxShadow: [
                                      BoxShadow(
                                        color: AppTheme.dtBlue.withOpacityValue(0.2),
                                        blurRadius: 20,
                                        spreadRadius: 5,
                                      ),
                                    ],
                                  ),
                                  child: Icon(
                                    Icons.check_circle,
                                    color: AppTheme.dtBlue,
                                    size: ResponsiveSize.getFontSize(60),
                                  ),
                                ),
                              ),
                              Container(
                                width: double.infinity,
                                margin: EdgeInsets.symmetric(
                                  vertical: ResponsiveSize.getHeight(32),
                                  horizontal: ResponsiveSize.getWidth(16),
                                ),
                                child: Column(
                                  children: [
                                    Text(
                                      l10n.purchaseSuccessTitle,
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        fontSize: ResponsiveSize.getFontSize(24),
                                        fontWeight: FontWeight.bold,
                                        color: AppTheme.dtBlue,
                                      ),
                                    ),
                                    SizedBox(height: ResponsiveSize.getHeight(16)),
                                    Text(
                                      l10n.purchaseSuccessMessage(widget.forfait.nom),
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        fontSize: ResponsiveSize.getFontSize(14),
                                        color: Colors.grey[700],
                                        height: 1.4,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              FadeTransition(
                                opacity: _fadeAnimation,
                                child: Container(
                                  width: double.infinity,
                                  padding: EdgeInsets.all(ResponsiveSize.getWidth(AppTheme.spacingM)),
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(ResponsiveSize.getWidth(AppTheme.radiusM)),
                                    border: Border.all(color: Colors.grey[100]!),
                                    boxShadow: [
                                      BoxShadow(
                                        color: Colors.black.withValues(alpha: 0.02),
                                        blurRadius: 10,
                                        offset: const Offset(0, 4),
                                      )
                                    ],
                                  ),
                                  child: Column(
                                    children: [
                                      _buildDetailRow(l10n.packageLabel, widget.forfait.nom),
                                      _buildDivider(),
                                      _buildDetailRow(l10n.recipientLabel, widget.phoneNumber),
                                      // Le nom, quand il y en avait un, sur sa propre ligne.
                                      if (widget.recipientName != null) ...[
                                        _buildDivider(),
                                        _buildDetailRow(l10n.recipientNameLabel, widget.recipientName!),
                                      ],
                                      _buildDivider(),
                                      _buildDetailRow(l10n.priceLabel, '${widget.forfait.prix} DJF'),
                                      _buildDivider(),
                                      _buildDetailRow(l10n.newBalance, '${nouveauSolde.toStringAsFixed(0)} DJF'),
                                      if (widget.forfait.data != null) ...[
                                        _buildDivider(),
                                        _buildDetailRow(l10n.internetLabel, widget.forfait.data!),
                                      ],
                                      _buildDivider(),
                                      _buildDetailRow(l10n.validityLabel, translateValidity(widget.forfait.validite, l10n)),
                                    ],
                                  ),
                                ),
                              ),
                              SizedBox(height: ResponsiveSize.getHeight(30)),
                              FadeTransition(
                                opacity: _fadeAnimation,
                                child: Column(
                                  children: [
                                    SizedBox(
                                      width: double.infinity,
                                      child: ElevatedButton(
                                        onPressed: _redirectToHome,
                                        style: ElevatedButton.styleFrom(
                                          backgroundColor: AppTheme.dtBlueDark,
                                          foregroundColor: Colors.white,
                                          padding: EdgeInsets.symmetric(vertical: ResponsiveSize.getHeight(16)),
                                          shape: RoundedRectangleBorder(
                                            borderRadius: BorderRadius.circular(ResponsiveSize.getWidth(12)),
                                          ),
                                          elevation: 0,
                                        ),
                                        child: Row(
                                          mainAxisAlignment: MainAxisAlignment.center,
                                          children: [
                                            const Icon(Icons.home_rounded),
                                            SizedBox(width: ResponsiveSize.getWidth(8)),
                                            Text(
                                              l10n.homeAction,
                                              style: const TextStyle(fontWeight: FontWeight.bold),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                    SizedBox(height: ResponsiveSize.getHeight(12)),
                                    Builder(
                                      builder: (buttonContext) => DtButton.secondary(
                                        label: l10n.receiptShareAction,
                                        icon: Icons.ios_share_rounded,
                                        onPressed: () => _shareReceipt(buttonContext, l10n),
                                      ),
                                    ),
                                    SizedBox(height: ResponsiveSize.getHeight(16)),
                                    if (!_redirectPaused)
                                    Container(
                                      padding: EdgeInsets.symmetric(
                                        horizontal: ResponsiveSize.getWidth(16),
                                        vertical: ResponsiveSize.getHeight(8),
                                      ),
                                      decoration: BoxDecoration(
                                        color: AppTheme.dtBlueDark.withOpacityValue(0.05),
                                        borderRadius: BorderRadius.circular(20),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(Icons.timer_outlined, size: 16, color: AppTheme.dtBlueDark.withOpacityValue(0.6)),
                                          const SizedBox(width: 8),
                                          Text(
                                            l10n.autoRedirect(_remainingSeconds),
                                            style: TextStyle(
                                              fontSize: ResponsiveSize.getFontSize(12),
                                              color: AppTheme.dtBlueDark.withOpacityValue(0.6),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              SizedBox(height: MediaQuery.of(context).padding.bottom + 20),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }


  Widget _buildDetailRow(String label, String value) {
    return Padding(
      padding: EdgeInsets.symmetric(vertical: ResponsiveSize.getHeight(8)),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: ResponsiveSize.getFontSize(14),
              color: Colors.grey[600],
            ),
          ),
          // Une valeur longue (un nom) passe à la ligne au lieu de déborder.
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: TextStyle(
                fontSize: ResponsiveSize.getFontSize(14),
                fontWeight: FontWeight.bold,
                color: AppTheme.dtBlueDark,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDivider() {
    return Divider(height: 1, color: Colors.grey[100]);
  }
}
