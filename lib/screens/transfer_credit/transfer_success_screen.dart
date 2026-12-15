import 'package:dtservices/constants/app_theme.dart';
import 'package:dtservices/widgets/glass_app_bar.dart';
import 'package:dtservices/extensions/color_extensions.dart';
import 'package:dtservices/screens/core/main_screen.dart';
import 'package:dtservices/utils/receipt.dart';
import 'package:dtservices/utils/responsive_size.dart';
import 'package:dtservices/widgets/dt_button.dart';
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'dart:async';
import '../../generated/l10n/app_localizations.dart';

class TransferSuccessScreen extends StatefulWidget {
  final String phoneNumber;
  final String recipient;
  final double amount;
  final double transferFee;

  /// Nom du destinataire montré sur l'écran de confirmation, s'il y en avait
  /// un : il a sa ligne ici et dans le reçu.
  final String? recipientName;

  const TransferSuccessScreen({
    super.key,
    required this.phoneNumber,
    required this.recipient,
    required this.amount,
    required this.transferFee,
    this.recipientName,
  });

  /// Reçu à partager. Pas de solde : le reçu se montre à quelqu'un d'autre.
  static Receipt receiptFor(
    AppLocalizations l10n, {
    required String phoneNumber,
    required String recipient,
    String? recipientName,
    required double amount,
    required double transferFee,
    required DateTime at,
  }) {
    return Receipt(
      title: l10n.transferTitle,
      lines: [
        (label: l10n.fromLabel, value: '+253 $phoneNumber'),
        (label: l10n.toLabel, value: '+253 $recipient'),
        if (recipientName != null)
          (label: l10n.recipientNameLabel, value: recipientName),
        (
          label: l10n.transferedAmount,
          value: '${amount.toStringAsFixed(0)} DJF',
        ),
        (
          label: l10n.transferFees,
          value: '${transferFee.toStringAsFixed(0)} DJF',
        ),
        (
          label: l10n.totalAmountLabel,
          value: '${(amount + transferFee).toStringAsFixed(0)} DJF',
        ),
        (
          label: l10n.dateKey,
          value: DateFormat('dd/MM/yyyy HH:mm').format(at),
        ),
      ],
    );
  }

  @override
  State<TransferSuccessScreen> createState() => _TransferSuccessScreenState();
}

class _TransferSuccessScreenState extends State<TransferSuccessScreen>
    with SingleTickerProviderStateMixin {
  late Timer _redirectTimer;
  int _remainingSeconds = 5; // Compte à rebours de 5 secondes
  bool _redirectPaused = false;
  // Heure du transfert, figée pour que le reçu ne porte pas l'heure du partage.
  final DateTime _transferredAt = DateTime.now();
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
          if (_remainingSeconds > 0) {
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

    TransferSuccessScreen.receiptFor(
      l10n,
      phoneNumber: widget.phoneNumber,
      recipient: widget.recipient,
      recipientName: widget.recipientName,
      amount: widget.amount,
      transferFee: widget.transferFee,
      at: _transferredAt,
    ).share(buttonContext);
  }

  void _redirectToHome() {
    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(builder: (context) => const MainScreen()),
      (route) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    ResponsiveSize.init(context);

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
                  GlassAppBar(title: AppLocalizations.of(context)!.transferSuccessTitle, showBack: false),
                  Expanded(
                    child: AnimatedBuilder(
          animation: _animationController,
          builder: (context, child) {
            return SingleChildScrollView(
              padding: EdgeInsets.all(
                ResponsiveSize.getWidth(AppTheme.spacingL),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.start,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  SizedBox(height: ResponsiveSize.getHeight(20)),

                  // Icône de succès avec animation
                  ScaleTransition(
                    scale: _scaleAnimation,
                    child: Container(
                      padding: EdgeInsets.all(
                        ResponsiveSize.getWidth(AppTheme.spacingL),
                      ),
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

                  // Container fixe pour les textes
                  Container(
                    width: double.infinity,
                    margin: EdgeInsets.symmetric(
                      vertical: ResponsiveSize.getHeight(32),
                      horizontal: ResponsiveSize.getWidth(16),
                    ),
                    child: Column(
                      children: [
                        // Titre
                        Text(
                          AppLocalizations.of(context)!.transferSuccessTitle,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: ResponsiveSize.getFontSize(24),
                            fontWeight: FontWeight.bold,
                            color: AppTheme.dtBlue,
                          ),
                        ),

                        SizedBox(height: ResponsiveSize.getHeight(16)),

                        // Message de confirmation
                        Text(
                          AppLocalizations.of(
                            context,
                          )!.transferSuccessMessage(widget.recipient),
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

                  // Détails du transfert avec fade
                  FadeTransition(
                    opacity: _fadeAnimation,
                    child: Container(
                      width: double.infinity,
                      padding: EdgeInsets.all(
                        ResponsiveSize.getWidth(AppTheme.spacingM),
                      ),
                      decoration: BoxDecoration(
                        color: Colors.grey[50],
                        borderRadius: BorderRadius.circular(
                          ResponsiveSize.getWidth(AppTheme.radiusM),
                        ),
                        border: Border.all(color: Colors.grey[200]!),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _buildDetailRow(
                            AppLocalizations.of(context)!.transferedAmount,
                            '${widget.amount.toStringAsFixed(0)} DJF',
                          ),
                          _buildDivider(),
                          _buildDetailRow(
                            AppLocalizations.of(context)!.transferFees,
                            '${widget.transferFee.toStringAsFixed(0)} DJF',
                          ),
                          _buildDivider(),
                          _buildDetailRow(
                            AppLocalizations.of(context)!.totalAmountLabel,
                            '${(widget.amount + widget.transferFee).toStringAsFixed(0)} DJF',
                          ),
                          _buildDivider(),
                          _buildDetailRow(
                            AppLocalizations.of(context)!.toLabel,
                            '+253 ${widget.recipient}',
                          ),
                          // Le nom, quand il y en avait un, sur sa propre ligne.
                          if (widget.recipientName != null) ...[
                            _buildDivider(),
                            _buildDetailRow(
                              AppLocalizations.of(context)!.recipientNameLabel,
                              widget.recipientName!,
                            ),
                          ],
                          _buildDivider(),
                          _buildDetailRow(
                            AppLocalizations.of(context)!.dateKey,
                            _getCurrentDate(),
                          ),
                        ],
                      ),
                    ),
                  ),

                  SizedBox(height: ResponsiveSize.getHeight(20)),

                  // Bouton pour retourner immédiatement à l'accueil avec fade
                  FadeTransition(
                    opacity: _fadeAnimation,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          width: double.infinity,
                          child: ElevatedButton(
                            onPressed: _redirectToHome,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppTheme.dtBlue,
                              foregroundColor: Colors.white,
                              padding: EdgeInsets.symmetric(
                                horizontal: ResponsiveSize.getWidth(
                                  AppTheme.spacingL,
                                ),
                                vertical: ResponsiveSize.getHeight(16),
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(
                                  ResponsiveSize.getWidth(AppTheme.radiusM),
                                ),
                              ),
                              elevation: 2,
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.home,
                                  size: ResponsiveSize.getFontSize(18),
                                ),
                                SizedBox(width: ResponsiveSize.getWidth(8)),
                                Text(
                                  AppLocalizations.of(context)!.homeAction,
                                  style: TextStyle(
                                    fontSize: ResponsiveSize.getFontSize(16),
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),

                        SizedBox(height: ResponsiveSize.getHeight(16)),

                        Builder(
                          builder: (buttonContext) => DtButton.secondary(
                            label: AppLocalizations.of(context)!.receiptShareAction,
                            icon: Icons.ios_share_rounded,
                            onPressed: () => _shareReceipt(
                              buttonContext,
                              AppLocalizations.of(context)!,
                            ),
                          ),
                        ),

                        SizedBox(height: ResponsiveSize.getHeight(16)),

                        // Compte à rebours
                        if (!_redirectPaused)
                        Container(
                          padding: EdgeInsets.symmetric(
                            horizontal: ResponsiveSize.getWidth(
                              AppTheme.spacingM,
                            ),
                            vertical: ResponsiveSize.getHeight(8),
                          ),
                          decoration: BoxDecoration(
                            color: AppTheme.dtBlueO10,
                            borderRadius: BorderRadius.circular(
                              ResponsiveSize.getWidth(20),
                            ),
                            border: Border.all(
                              color: AppTheme.dtBlueO30,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.timer,
                                color: AppTheme.dtBlue,
                                size: ResponsiveSize.getFontSize(16),
                              ),
                              SizedBox(width: ResponsiveSize.getWidth(6)),
                              Text(
                                AppLocalizations.of(
                                  context,
                                )!.autoRedirect(_remainingSeconds),
                                style: TextStyle(
                                  fontSize: ResponsiveSize.getFontSize(12),
                                  color: AppTheme.dtBlue,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                        ),

                        // Espace pour le safe area
                        SizedBox(
                          height: MediaQuery.of(context).padding.bottom + 16,
                        ),
                      ],
                    ),
                  ),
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
      padding: EdgeInsets.symmetric(vertical: ResponsiveSize.getHeight(4)),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: ResponsiveSize.getFontSize(15),
              color: Colors.grey[600],
            ),
          ),
          // Une valeur longue (un nom) passe à la ligne au lieu de déborder.
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: TextStyle(
                fontSize: ResponsiveSize.getFontSize(15),
                fontWeight: FontWeight.bold,
                color: AppTheme.dtBlue,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDivider() {
    return Divider(
      height: ResponsiveSize.getHeight(AppTheme.spacingS),
      color: Colors.grey[300],
    );
  }

  String _getCurrentDate() {
    final now = DateTime.now();
    return '${now.day.toString().padLeft(2, '0')}/${now.month.toString().padLeft(2, '0')}/${now.year}';
  }
}
