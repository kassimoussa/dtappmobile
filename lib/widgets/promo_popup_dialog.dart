import 'package:material_ui/material_ui.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:url_launcher/url_launcher.dart';
import '../models/popup.dart';
import '../services/popup_service.dart';
import '../constants/app_theme.dart';
import '../utils/responsive_size.dart';
import '../utils/safe_link.dart';

class PromoPopupDialog {
  /// Affiché une seule fois par session (réinitialisé au redémarrage de l'app).
  static bool _shownThisSession = false;

  static Future<void> showIfAvailable(BuildContext context) async {
    if (_shownThisSession) return;

    final popup = await PopupService.getPopup();
    if (popup == null) return;
    if (!context.mounted) return;

    _shownThisSession = true;

    if (!context.mounted) return;

    _show(context, popup);

    // Fermeture automatique après 3 secondes
    Future.delayed(const Duration(seconds: 3), () {
      if (context.mounted) Navigator.of(context, rootNavigator: true).maybePop();
    });
  }

  /// Réinitialise le flag (utile après déconnexion).
  static void resetSession() => _shownThisSession = false;

  static void _show(BuildContext context, PromoPopup popup) {
    showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: Colors.black54,
      transitionDuration: const Duration(milliseconds: 400),
      transitionBuilder: (context, animation, secondaryAnimation, child) {
        final curve = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutBack,
        );
        return FadeTransition(
          opacity: animation,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.8, end: 1.0).animate(curve),
            child: child,
          ),
        );
      },
      pageBuilder: (context, animation, secondaryAnimation) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: EdgeInsets.symmetric(
          horizontal: ResponsiveSize.getWidth(24),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Bouton fermer
            Align(
              alignment: Alignment.topRight,
              child: GestureDetector(
                onTap: () => Navigator.of(context).pop(),
                child: Container(
                  padding: const EdgeInsets.all(4),
                  decoration: const BoxDecoration(
                    color: Colors.white,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.close,
                    color: AppTheme.dtBlue,
                    size: ResponsiveSize.getFontSize(22),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            // Image
            GestureDetector(
              onTap: () => _onTap(context, popup),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(
                  ResponsiveSize.getWidth(AppTheme.radiusM),
                ),
                child: CachedNetworkImage(
                  imageUrl: popup.imageUrl,
                  fit: BoxFit.contain,
                  width: double.infinity,
                  placeholder: (context, url) => SizedBox(
                    height: ResponsiveSize.getHeight(300),
                    child: const Center(
                      child: CircularProgressIndicator(
                        valueColor: AlwaysStoppedAnimation<Color>(
                          AppTheme.dtYellow,
                        ),
                      ),
                    ),
                  ),
                  errorWidget: (context, url, error) {
                    // Fermer le dialog si l'image ne charge pas
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (context.mounted) Navigator.of(context).pop();
                    });
                    return const SizedBox.shrink();
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  static Future<void> _onTap(BuildContext context, PromoPopup popup) async {
    // Lien venu du serveur : HTTPS seulement (voir parseWebLink), sans
    // canLaunchUrl qui répond « non » sur Android 11+ faute de <queries>.
    final uri = parseWebLink(popup.link);
    if (uri == null) return;
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (e) {
      debugPrint('Popup : ouverture du lien impossible ($e)');
    }
  }
}
