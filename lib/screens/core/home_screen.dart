// lib/screens/core/home_screen.dart
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import 'package:dtservices/screens/achat_forfait/forfait_recipient_screen.dart';
import 'package:dtservices/screens/agencies/agencies_screen.dart';
import 'package:dtservices/screens/forfaits_actifs/forfaits_actifs_screen.dart';
import 'package:dtservices/screens/auth/login_screen.dart';
import 'package:dtservices/screens/transfer_credit/transfer_input_screen.dart';
import 'package:dtservices/screens/refill/refill_recipient_screen.dart';
import 'package:dtservices/screens/speedtest/speedtest_native_screen.dart';
import 'package:dtservices/services/user_session.dart';

import '../../providers/balance_provider.dart';
import '../../services/forfait_actif_service.dart';
import '../../services/notification_store.dart';
import '../../services/offers_service.dart';
import '../../services/profile_cache.dart';
import '../../services/profile_service.dart';
import '../notifications/notifications_screen.dart';
import '../user/profile_screen.dart';

import '../../constants/app_theme.dart';
import '../../utils/responsive_size.dart';
import '../../routes/custom_route_transitions.dart';
import '../../generated/l10n/app_localizations.dart';
import '../../widgets/banner_slider.dart';
import '../../models/seasonal_event.dart';
import '../../services/seasonal_event_service.dart';
import '../../widgets/seasonal_animation.dart';
import '../../widgets/seasonal_banner_strip.dart';
import '../../services/banner_service.dart';
import '../../providers/topup_provider.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  bool _showMainBalance = false;
  bool _showBonusBalance = false;
  String _normalPhoneNumber = '';
  final PageController _balancePageController = PageController(
    viewportFraction: 0.92,
  );
  int _currentBalancePage = 0;
  Key _bannerSliderKey = UniqueKey();
  final _notifStore = NotificationStore();

  /// Recalculé à chaque mise en page d'après la hauteur disponible
  _HomeMetrics _metrics = const _HomeMetrics(0);

  /// Hauteur réservée sous la barre d'état aux décors d'événement
  /// (emplacement `header_strip`) : 0 tant qu'aucun événement ne l'utilise.
  double get _eventStrip =>
      SeasonalEventService.has(SeasonalPlacement.headerStrip)
          ? ResponsiveSize.getHeight(56)
          : 0;

  // Écran « Nos agences » monté en overlay persistant : la carte Google Maps
  // est ainsi construite une seule fois (au premier affichage) puis conservée,
  // au lieu d'être recréée à chaque ouverture via un Navigator.push.
  bool _agenciesOpen = false;
  bool _agenciesEverOpened = false;

  void _openAgencies() {
    setState(() {
      _agenciesOpen = true;
      _agenciesEverOpened = true;
    });
  }

  void _closeAgencies() {
    setState(() => _agenciesOpen = false);
  }

  @override
  void initState() {
    super.initState();
    _notifStore.addListener(_onNotifChanged);
    SeasonalEventService.active.addListener(_onNotifChanged);
    // Le prénom de l'en-tête suit le profil (chargé ci-dessous, ou modifié
    // depuis l'onglet profil).
    ProfileCache.profile.addListener(_onNotifChanged);
    _loadUserData();
  }

  void _onNotifChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _notifStore.removeListener(_onNotifChanged);
    SeasonalEventService.active.removeListener(_onNotifChanged);
    ProfileCache.profile.removeListener(_onNotifChanged);
    _balancePageController.dispose();
    super.dispose();
  }

  Future<void> _loadUserData() async {
    await _loadPhoneNumber();
    if (mounted) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        context.read<BalanceProvider>().loadBalance();
        OffersService.prefetch();
        // Sans attendre : l'en-tête affiche le numéro jusqu'à l'arrivée du
        // prénom, et reste sur le numéro si le profil n'en a pas.
        ProfileService.getUserProfile();
        // Garde les rappels d'expiration des forfaits à jour sans que
        // l'utilisateur ouvre « Mes forfaits » (au plus une requête / 6 h).
        ForfaitActifService.refreshRemindersIfStale();
      });
    }
  }

  Future<void> _loadPhoneNumber() async {
    try {
      final phoneNumber = await UserSession.getPhoneNumber();
      if (phoneNumber == null || phoneNumber.isEmpty) {
        if (!mounted) return;
        Navigator.of(context).pushAndRemoveUntil(
          CustomRouteTransitions.fadeScaleRoute(page: const LoginScreen()),
          (route) => false,
        );
        return;
      }
      if (mounted) setState(() => _normalPhoneNumber = phoneNumber);
    } catch (e) {
      debugPrint('Erreur lors du chargement du numéro: $e');
    }
  }

  Future<void> _handleRefresh() async {
    // Invalider le cache pour forcer le rechargement des bannières
    BannerService.clearCache();

    // Relire l'événement saisonnier sans faire attendre l'indicateur : il se
    // met à jour tout seul à l'arrivée de la réponse.
    SeasonalEventService.refresh();

    // Lancer les rafraîchissements en parallèle
    final futures = <Future>[
      context.read<BalanceProvider>().refreshBalance(),
      ProfileService.getUserProfile(),
    ];

    // Rafraîchir TopUp si une session est active
    final topUpProvider = context.read<TopUpProvider>();
    if (topUpProvider.hasActiveSession) {
      futures.add(topUpProvider.refreshBalances());
    }

    await Future.wait(futures);

    // Mettre à jour la clé pour forcer le BannerSlider à se reconstruire
    if (mounted) {
      setState(() {
        _bannerSliderKey = UniqueKey();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    ResponsiveSize.init(context);
    final l10n = AppLocalizations.of(context)!;

    return PopScope(
      // Quand l'overlay agences est ouvert, le bouton retour le referme
      // au lieu de quitter le home.
      canPop: !_agenciesOpen,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && _agenciesOpen) _closeAgencies();
      },
      child: Scaffold(
        backgroundColor: AppTheme.backgroundGrey,
        body: Stack(
          children: [
            LayoutBuilder(
              builder: (context, constraints) {
                _metrics = _HomeMetrics.fit(
                  viewportHeight: constraints.maxHeight,
                  topInset:
                      MediaQuery.paddingOf(context).top +
                      _eventStrip +
                      SeasonalBannerStrip.extraHeight,
                );

                return RefreshIndicator(
                  onRefresh: _handleRefresh,
                  color: AppTheme.dtBlue,
                  backgroundColor: Colors.white,
                  child: SingleChildScrollView(
                    physics: const AlwaysScrollableScrollPhysics(
                      parent: BouncingScrollPhysics(),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Premium Header with Swipable Cards
                        RepaintBoundary(
                          child: Consumer<BalanceProvider>(
                            builder:
                                (context, balanceProvider, _) =>
                                    _buildHeroCard(balanceProvider, l10n),
                          ),
                        ),

                        Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: ResponsiveSize.getWidth(20),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              SizedBox(height: _metrics.beforeTitle),

                              // Titre section actions
                              Text(
                                l10n.quickActions,
                                style: AppTheme.subheadingStyle,
                              ),

                              SizedBox(height: _metrics.afterTitle),

                              // Actions rapides
                              _buildQuickActions(l10n),

                              SizedBox(height: _metrics.beforeBanner),

                              // Bandeau d'événement (vide hors événement)
                              const SeasonalBannerStrip(),

                              // Bannières
                              Container(
                                decoration: AppTheme.cardDecoration.copyWith(
                                  borderRadius: BorderRadius.circular(20),
                                ),
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(20),
                                  child: BannerSlider(key: _bannerSliderKey),
                                ),
                              ),

                              SizedBox(height: _metrics.bottomGap),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
            // Overlay « Nos agences » : monté au premier affichage puis conservé
            // vivant (Offstage quand fermé) → la carte Google Maps n'est plus
            // recréée à chaque ouverture de l'écran.
            if (_agenciesEverOpened)
              Offstage(
                offstage: !_agenciesOpen,
                child: TickerMode(
                  enabled: _agenciesOpen,
                  child: AgenciesScreen(onClose: _closeAgencies),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeroCard(
    BalanceProvider balanceProvider,
    AppLocalizations l10n,
  ) {
    return Stack(
      children: [
        // Background Gradient that spans top half organically
        Container(
          height: _metrics.heroBackground + _eventStrip,
          width: double.infinity,
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [AppTheme.dtBlueDark, AppTheme.dtBlueDark],
            ),
            borderRadius: BorderRadius.only(
              bottomLeft: Radius.circular(40),
              bottomRight: Radius.circular(40),
            ),
          ),
        ),

        // Emplacement `header_strip` : décors d'événement (lanternes, croissant)
        // dans la bande réservée sous la barre d'état, derrière le contenu.
        if (_eventStrip > 0)
          Positioned(
            top: MediaQuery.paddingOf(context).top,
            left: 0,
            right: 0,
            height: _eventStrip,
            child: const SeasonalSlot(SeasonalPlacement.headerStrip),
          ),

        SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(height: _eventStrip),
              SizedBox(height: _metrics.topGap),
              _buildGlassAppBar(l10n),
              SizedBox(height: _metrics.afterAppBar),

              // Swipeable Cards
              RepaintBoundary(
                child: Consumer<BalanceProvider>(
                  builder:
                      (context, balanceProvider, _) =>
                          _buildSwipeableBalances(balanceProvider, l10n),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildGlassAppBar(AppLocalizations l10n) {
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: ResponsiveSize.getWidth(20)),
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: ResponsiveSize.getWidth(16),
          vertical: _metrics.appBarPadding,
        ),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: Colors.white.withValues(alpha: 0.2)),
        ),
        child: Row(
          children: [
            Container(
              padding: EdgeInsets.symmetric(
                horizontal: ResponsiveSize.getWidth(8),
                vertical: ResponsiveSize.getHeight(4),
              ),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Image.asset(
                'assets/logos/dtlogo-img-wbg.png',
                height: ResponsiveSize.getHeight(24),
                cacheWidth: 120,
              ),
            ),
            const Spacer(),
            Padding(
              padding: EdgeInsets.symmetric(
                horizontal: ResponsiveSize.getWidth(8),
              ),
              child: Text(
                l10n.welcomeMessage(
                  ProfileCache.firstName(ProfileCache.profile.value) ??
                      _normalPhoneNumber,
                ),
                style: TextStyle(
                  fontFamily: 'Outfit',
                  color: Colors.white,
                  fontSize: ResponsiveSize.getFontSize(14),
                  fontWeight: FontWeight.w500,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const Spacer(),
            SizedBox(width: ResponsiveSize.getWidth(8)),
            GestureDetector(
              onTap:
                  () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const NotificationsScreen(),
                    ),
                  ),
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Container(
                    padding: EdgeInsets.all(ResponsiveSize.getWidth(8)),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Colors.white.withValues(alpha: 0.2),
                    ),
                    child: Icon(
                      Icons.notifications_rounded,
                      color: Colors.white,
                      size: ResponsiveSize.getFontSize(20),
                    ),
                  ),
                  if (_notifStore.badgeCount > 0)
                    Positioned(
                      top: -2,
                      right: -2,
                      child: Container(
                        padding: const EdgeInsets.all(3),
                        decoration: const BoxDecoration(
                          color: Color(0xFFD32F2F),
                          shape: BoxShape.circle,
                        ),
                        constraints: const BoxConstraints(
                          minWidth: 16,
                          minHeight: 16,
                        ),
                        child: Text(
                          _notifStore.badgeCount > 99
                              ? '99+'
                              : '${_notifStore.badgeCount}',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 9,
                            fontWeight: FontWeight.bold,
                          ),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            SizedBox(width: ResponsiveSize.getWidth(8)),
            GestureDetector(
              onTap:
                  () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const ProfileScreen()),
                  ),
              child: Container(
                padding: EdgeInsets.all(ResponsiveSize.getWidth(8)),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.white.withValues(alpha: 0.2),
                ),
                child: Icon(
                  Icons.person_rounded,
                  color: Colors.white,
                  size: ResponsiveSize.getFontSize(20),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSwipeableBalances(
    BalanceProvider balanceProvider,
    AppLocalizations l10n,
  ) {
    return Column(
      children: [
        SizedBox(
          height: _metrics.cards,
          child: PageView(
            controller: _balancePageController,
            onPageChanged: (int page) {
              setState(() {
                _currentBalancePage = page;
              });
            },
            children: [
              _buildCreditCard(
                title: l10n.mainAccount,
                amount: '${balanceProvider.solde.toStringAsFixed(0)} DJF',
                icon: Icons.account_balance_wallet_rounded,
                colorStart: Colors.white,
                colorEnd: Colors.white,
                textDark: true,
                isLoading: balanceProvider.isLoading,
                dateExp: balanceProvider.dateExpiration,
                l10n: l10n,
                isVisible: _showMainBalance,
                onToggleVisibility:
                    () => setState(() => _showMainBalance = !_showMainBalance),
              ),
              _buildCreditCard(
                title: l10n.bonusBalance,
                amount: '${balanceProvider.bonus.toStringAsFixed(2)} DJF',
                icon: Icons.card_giftcard_rounded,
                colorStart: Colors.white,
                colorEnd: Colors.white,
                textDark: true,
                isLoading: balanceProvider.isLoading,
                dateExp: null,
                l10n: l10n,
                isVisible: _showBonusBalance,
                onToggleVisibility:
                    () =>
                        setState(() => _showBonusBalance = !_showBonusBalance),
              ),
            ],
          ),
        ),
        SizedBox(height: _metrics.beforeDots),
        // Indicateur de page : ronds, sur le fond clair sous les cartes (le bleu
        // s'arrête au-dessus). Le rond inactif doit rester visible, sinon on ne
        // voit pas qu'il existe une deuxième carte.
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: List.generate(2, (index) {
            final dot = ResponsiveSize.getWidth(8);
            return AnimatedContainer(
              duration: const Duration(milliseconds: 300),
              margin: EdgeInsets.symmetric(
                horizontal: ResponsiveSize.getWidth(4),
              ),
              height: dot,
              width: dot,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color:
                    _currentBalancePage == index
                        ? AppTheme.dtBlue
                        : AppTheme.dtBlueO30,
              ),
            );
          }),
        ),
      ],
    );
  }

  // La date de supervision renvoyee par l'API est au format "15/08/2026"
  bool _isDateExpired(String dateString) {
    try {
      final date = DateFormat('dd/MM/yyyy').parseStrict(dateString);
      final now = DateTime.now();
      return date.isBefore(DateTime(now.year, now.month, now.day));
    } catch (e) {
      // Format inattendu : on n'affiche pas d'alerte plutot qu'une fausse
      return false;
    }
  }

  Widget _buildCreditCard({
    required String title,
    required String amount,
    required IconData icon,
    required Color colorStart,
    required Color colorEnd,
    required bool isLoading,
    required String? dateExp,
    required AppLocalizations l10n,
    bool textDark = false,
    required bool isVisible,
    required VoidCallback onToggleVisibility,
  }) {
    final textColor = textDark ? AppTheme.textPrimary : Colors.white;

    // 'N/A' est la valeur par defaut du provider quand l'API ne renvoie rien
    final String? expiry =
        (dateExp != null && dateExp.isNotEmpty && dateExp != 'N/A')
            ? dateExp
            : null;
    final bool isExpired = expiry != null && _isDateExpired(expiry);
    final Color expiryColor =
        isExpired
            ? (textDark ? Colors.red.shade700 : Colors.red.shade200)
            : textColor.withValues(alpha: 0.8);

    return Container(
      margin: EdgeInsets.symmetric(horizontal: ResponsiveSize.getWidth(8)),
      padding: EdgeInsets.symmetric(
        horizontal: ResponsiveSize.getWidth(16),
        vertical: _metrics.cardPadding,
      ),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [colorStart, colorEnd],
        ),
        borderRadius: BorderRadius.circular(28),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.08),
            blurRadius: 24,
            offset: const Offset(0, 8),
          ),
        ],
        border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
      ),
      child: Stack(
        children: [
          // Emplacement `card_corner` : pendant un événement, l'animation prend
          // la place de l'icône décorative grisée.
          if (SeasonalEventService.has(SeasonalPlacement.cardCorner))
            const Positioned.fill(
              child: SeasonalSlot(SeasonalPlacement.cardCorner),
            )
          else
            // Decorative background icon
            Positioned(
              right: -20,
              bottom: -20,
              child: Icon(
                icon,
                size: ResponsiveSize.getHeight(90),
                color: textColor.withValues(alpha: 0.1),
              ),
            ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontFamily: 'Inter',
                      color: textColor.withValues(alpha: 0.9),
                      fontSize: ResponsiveSize.getFontSize(14),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  GestureDetector(
                    onTap: onToggleVisibility,
                    child: Container(
                      padding: EdgeInsets.all(ResponsiveSize.getWidth(6)),
                      decoration: BoxDecoration(
                        color: textColor.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(
                        isVisible
                            ? Icons.visibility_rounded
                            : Icons.visibility_off_rounded,
                        color: textColor,
                        size: ResponsiveSize.getFontSize(18),
                      ),
                    ),
                  ),
                ],
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    if (isLoading)
                      SizedBox(
                        height: ResponsiveSize.getHeight(24),
                        width: ResponsiveSize.getHeight(24),
                        child: CircularProgressIndicator(
                          color: textColor,
                          strokeWidth: 2,
                        ),
                      )
                    else
                      Text(
                        isVisible ? amount : '••••••••',
                        style: TextStyle(
                          fontFamily: 'Outfit',
                          color: textColor,
                          fontSize: ResponsiveSize.getFontSize(28),
                          fontWeight: FontWeight.bold,
                          letterSpacing: isVisible ? 0 : 4.0,
                        ),
                      ),
                    if (expiry != null && !isLoading) ...[
                      SizedBox(height: ResponsiveSize.getHeight(6)),
                      Row(
                        children: [
                          Icon(
                            isExpired
                                ? Icons.warning_amber_rounded
                                : Icons.schedule_rounded,
                            size: 14,
                            color: expiryColor,
                          ),
                          SizedBox(width: ResponsiveSize.getWidth(6)),
                          Flexible(
                            child: Text(
                              isExpired
                                  ? l10n.expiredOn(expiry)
                                  : l10n.expiresOn(expiry),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontFamily: 'Inter',
                                color: expiryColor,
                                fontSize: ResponsiveSize.getFontSize(12),
                                fontWeight:
                                    isExpired
                                        ? FontWeight.w600
                                        : FontWeight.normal,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildQuickActions(AppLocalizations l10n) {
    return Column(
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: _buildUnifiedAction(
                icon: Icons.local_mall_rounded,
                label: l10n.buyPackage,
                onTap:
                    () => Navigator.push(
                      context,
                      CustomRouteTransitions.slideRightRoute(
                        page: ForfaitRecipientScreen(
                          phoneNumber: _normalPhoneNumber,
                        ),
                      ),
                    ),
              ),
            ),
            SizedBox(width: ResponsiveSize.getWidth(12)),
            Expanded(
              child: _buildUnifiedAction(
                icon: Icons.add_circle_rounded,
                label: l10n.creditRefill,
                onTap:
                    () => Navigator.push(
                      context,
                      CustomRouteTransitions.slideRightRoute(
                        page: RefillRecipientScreen(
                          phoneNumber: _normalPhoneNumber,
                        ),
                      ),
                    ),
              ),
            ),
            SizedBox(width: ResponsiveSize.getWidth(12)),
            Expanded(
              child: _buildUnifiedAction(
                icon: Icons.inventory_2_rounded,
                label: l10n.myPackages,
                onTap:
                    () => Navigator.push(
                      context,
                      CustomRouteTransitions.slideRightRoute(
                        page: const ForfaitsActifsScreen(),
                      ),
                    ),
              ),
            ),
          ],
        ),
        SizedBox(height: _metrics.actionRowGap),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: _buildUnifiedAction(
                icon: Icons.send_rounded,
                label: l10n.creditTransfer,
                onTap:
                    () => Navigator.push(
                      context,
                      CustomRouteTransitions.slideRightRoute(
                        page: TransferInputScreen(
                          phoneNumber: _normalPhoneNumber,
                        ),
                      ),
                    ),
              ),
            ),
            SizedBox(width: ResponsiveSize.getWidth(12)),
            Expanded(
              child: _buildUnifiedAction(
                icon: Icons.location_on_rounded,
                label: l10n.ourAgencies,
                onTap: _openAgencies,
              ),
            ),
            SizedBox(width: ResponsiveSize.getWidth(12)),
            Expanded(
              child: _buildUnifiedAction(
                icon: Icons.speed_rounded,
                label: l10n.speedTest,
                onTap:
                    () => Navigator.push(
                      context,
                      CustomRouteTransitions.slideRightRoute(
                        page: const SpeedtestNativeScreen(),
                      ),
                    ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildUnifiedAction({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: EdgeInsets.all(_metrics.actionIconPadding),
            decoration: AppTheme.cardDecoration.copyWith(
              borderRadius: BorderRadius.circular(16),
            ),
            child: Icon(
              icon,
              color: AppTheme.dtBlueDark,
              size: ResponsiveSize.getFontSize(24),
            ),
          ),
          SizedBox(height: _metrics.actionLabelGap),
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
    );
  }
}

/// Dimensions verticales de l'accueil
///
/// ResponsiveSize dérive toutes les hauteurs de la largeur : sur un écran
/// court pour sa largeur (16:9 comme 360x640 ou 411x731, iPhone SE…), le
/// contenu dépassait et la bannière passait sous la barre de navigation.
/// Les espacements et les cartes sont alors resserrés juste de ce qu'il faut,
/// de la maquette d'origine ([tightness] = 0) au plus serré (1). Les textes et
/// les icônes gardent leur taille ; les écrans assez hauts ne changent pas.
class _HomeMetrics {
  const _HomeMetrics(this.tightness);

  /// Hauteur du contenu sous la barre d'état jusqu'au bas de la bannière,
  /// petite marge comprise, en unités de maquette (375 de large)
  static const double _designContentHeight = 646;

  /// Hauteur récupérable en resserrant au maximum, en unités de maquette :
  /// somme des écarts entre valeurs d'origine et valeurs serrées ci-dessous,
  /// comptés autant de fois qu'ils apparaissent au-dessus de la bannière
  static const double _designCompressible = 110;

  factory _HomeMetrics.fit({
    required double viewportHeight,
    required double topInset,
  }) {
    final missing =
        topInset +
        ResponsiveSize.getHeight(_designContentHeight) -
        viewportHeight;
    return _HomeMetrics(
      (missing / ResponsiveSize.getHeight(_designCompressible)).clamp(0.0, 1.0),
    );
  }

  final double tightness;

  double _v(double roomy, double tight) =>
      ResponsiveSize.getHeight(roomy + (tight - roomy) * tightness);

  /// Fond bleu : suit tout ce qui rétrécit au-dessus du bas des cartes
  double get heroBackground => _v(230, 182);
  double get topGap => _v(12, 4);
  double get appBarPadding => _v(12, 6);
  double get afterAppBar => _v(24, 12);
  double get cards => _v(140, 124);
  double get cardPadding => _v(16, 12);
  double get beforeDots => _v(16, 8);
  double get beforeTitle => _v(10, 6);
  double get afterTitle => _v(16, 10);
  double get actionIconPadding => _v(12, 9);
  double get actionLabelGap => _v(6, 4);
  double get actionRowGap => _v(20, 10);
  double get beforeBanner => _v(32, 14);
  double get bottomGap => _v(32, 16);
}
