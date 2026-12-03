// lib/screens/core/main_screen.dart
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../constants/app_theme.dart';
import '../../providers/auth_provider.dart';
import '../auth/consent_gate.dart';
import '../auth/login_screen.dart';
import '../../utils/responsive_size.dart';
import '../../generated/l10n/app_localizations.dart';
import '../../models/seasonal_event.dart';
import '../../widgets/promo_popup_dialog.dart';
import '../../widgets/seasonal_animation.dart';
import 'home_screen.dart';
import '../topup/home/topup_home_screen.dart';
import '../user/history_screen.dart';

class MainScreen extends StatefulWidget {
  const MainScreen({super.key});

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> with TickerProviderStateMixin {
  int _currentNavIndex = 0;
  late AnimationController _animationController;
  late Animation<double> _iconScaleAnimation;

  @override
  void initState() {
    super.initState();
    _animationController = AnimationController(
      duration: const Duration(milliseconds: 300),
      vsync: this,
    );
    _iconScaleAnimation = _animationController
        .drive(Tween<double>(begin: 0.0, end: 1.0)
            .chain(CurveTween(curve: Curves.elasticOut)))
        .drive(Tween<double>(begin: 1.0, end: 1.2));

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _enforceConsent();
    });
  }

  /// Portillon de consentement, placé ici plutôt que sur chaque écran
  /// d'authentification : quatre chemins mènent à MainScreen (PIN, OTP,
  /// création de PIN, réinitialisation) et les futurs seraient à instrumenter
  /// un par un. Ici, tout passage par l'accueil est couvert.
  ///
  /// La promo n'est proposée qu'une fois le consentement en règle : elle n'a
  /// rien à faire par-dessus un écran juridique bloquant.
  Future<void> _enforceConsent() async {
    final accepted = await ConsentGate.enforce(context);
    if (!mounted) return;

    if (!accepted) {
      // Refus d'un document devenu obligatoire : on ferme la session. Un
      // utilisateur qui change d'avis accepte à la reconnexion.
      await context.read<AuthProvider>().logout();
      if (!mounted) return;
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const LoginScreen()),
        (route) => false,
      );
      return;
    }

    if (!mounted) return;
    PromoPopupDialog.showIfAvailable(context);
  }

  @override
  void dispose() {
    _animationController.dispose();
    super.dispose();
  }

  void _onTabTapped(int index) {
    if (index == _currentNavIndex) return;
    setState(() => _currentNavIndex = index);
    _animationController.reset();
    _animationController.forward();
  }

  @override
  Widget build(BuildContext context) {
    ResponsiveSize.init(context);

    return Stack(
      children: [
        Scaffold(
          backgroundColor: Colors.white,
          body: IndexedStack(
            index: _currentNavIndex,
            children: const [
              HomeScreen(),
              HistoryScreen(),
              TopUpHomeScreen(),
            ],
          ),
          bottomNavigationBar: RepaintBoundary(child: _buildAnimatedBottomNavigationBar()),
        ),
        // Emplacement `overlay` : effet plein écran (confettis, feux d'artifice)
        // par-dessus tout, barre du bas comprise, sans bloquer les touches.
        const Positioned.fill(
          child: SeasonalSlot(SeasonalPlacement.overlay),
        ),
      ],
    );
  }

  Widget _buildAnimatedBottomNavigationBar() {
    return AnimatedBuilder(
      animation: _animationController,
      builder: (context, child) {
        return Container(
          decoration: BoxDecoration(
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.1),
                blurRadius: 10,
                offset: const Offset(0, -2),
              ),
            ],
          ),
          child: BottomNavigationBar(
            currentIndex: _currentNavIndex,
            onTap: _onTabTapped,
            type: BottomNavigationBarType.fixed,
            backgroundColor: Colors.white,
            selectedItemColor: AppTheme.dtBlue,
            unselectedItemColor: Colors.grey[600],
            selectedLabelStyle: TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: ResponsiveSize.getFontSize(12),
            ),
            unselectedLabelStyle: TextStyle(
              fontSize: ResponsiveSize.getFontSize(11),
            ),
            items: [
              BottomNavigationBarItem(
                icon: _buildAnimatedIcon(Icons.home, 0),
                label: AppLocalizations.of(context)!.navHome,
              ),
              BottomNavigationBarItem(
                icon: _buildAnimatedIcon(Icons.history, 1),
                label: AppLocalizations.of(context)!.navHistory,
              ),
              BottomNavigationBarItem(
                icon: _buildAnimatedIcon(Icons.phone, 2),
                label: AppLocalizations.of(context)!.navMyLine,
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildAnimatedIcon(IconData icon, int index) {
    final isSelected = _currentNavIndex == index;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeInOut,
      padding: EdgeInsets.all(ResponsiveSize.getWidth(isSelected ? 8 : 4)),
      decoration: BoxDecoration(
        color: isSelected
            ? AppTheme.dtBlue.withValues(alpha: 0.1)
            : Colors.transparent,
        borderRadius:
            BorderRadius.circular(ResponsiveSize.getWidth(AppTheme.radiusM)),
      ),
      child: ScaleTransition(
        scale: isSelected ? _iconScaleAnimation : const AlwaysStoppedAnimation(1.0),
        child: Icon(
          icon,
          size: ResponsiveSize.getFontSize(isSelected ? 26 : 24),
          color: isSelected ? AppTheme.dtBlue : Colors.grey[600],
        ),
      ),
    );
  }
}

// ─── Cloche avec badge ────────────────────────────────────────────────────────

