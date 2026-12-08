// lib/widgets/screen_snack_bars.dart
import 'package:material_ui/material_ui.dart';

import '../utils/responsive_size.dart';

/// Durée d'affichage d'un bandeau d'erreur : de quoi lire trois lignes.
const Duration errorSnackBarDuration = Duration(seconds: 5);

/// Pour un message long (issue inconnue, débit non confirmé), à lire en entier.
const Duration longErrorSnackBarDuration = Duration(seconds: 10);

/// Bandeau d'erreur des écrans de paiement.
///
/// **Sans bouton d'action**, et c'est voulu :
/// - un SnackBar qui porte une action ne se ferme jamais tout seul
///   (`persist` vaut `action != null` dans material_ui) : il restait affiché
///   d'écran en écran, jusqu'à la page de connexion ;
/// - « Réessayer » relançait un paiement alors qu'après une coupure on ne sait
///   pas si le premier a abouti (risque de payer deux fois). Le bouton de
///   confirmation de l'écran reste là pour réessayer en connaissance de cause.
SnackBar errorSnackBar(String message) {
  return SnackBar(
    content: Row(
      children: [
        const Icon(Icons.error_outline, color: Colors.white),
        SizedBox(width: ResponsiveSize.getWidth(8)),
        Expanded(
          child: Text(
            message,
            style: TextStyle(
              fontSize: ResponsiveSize.getFontSize(14),
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ],
    ),
    backgroundColor: Colors.red[600],
    duration:
        message.length > 100
            ? longErrorSnackBarDuration
            : errorSnackBarDuration,
    persist: false,
    behavior: SnackBarBehavior.floating,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(ResponsiveSize.getWidth(8)),
    ),
  );
}

/// Bandeaux qui disparaissent avec l'écran qui les a affichés.
///
/// Le `ScaffoldMessenger` est celui de l'app entière : sans cela, un bandeau
/// encore visible quand on quitte l'écran reste affiché sur les suivants.
mixin ScreenSnackBars<T extends StatefulWidget> on State<T> {
  ScaffoldMessengerState? _snackBarMessenger;
  int _snackBarCount = 0;
  int? _visibleSnackBar;

  /// Remplace le bandeau courant par [bar] ; il sera retiré si l'écran se
  /// ferme avant lui.
  void showScreenSnackBar(SnackBar bar) {
    final messenger = ScaffoldMessenger.of(context)..hideCurrentSnackBar();
    final id = ++_snackBarCount;
    _snackBarMessenger = messenger;
    _visibleSnackBar = id;
    messenger.showSnackBar(bar).closed.then((_) {
      // Le bandeau précédent se ferme après l'affichage du suivant : ne pas
      // effacer la trace de celui qui est à l'écran.
      if (_visibleSnackBar == id) _visibleSnackBar = null;
    });
  }

  @override
  void dispose() {
    final messenger = _snackBarMessenger;
    if (_visibleSnackBar != null && messenger != null) {
      // Pas pendant dispose : l'arbre est verrouillé et le messenger ne doit
      // pas être reconstruit à ce moment-là.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (messenger.mounted) messenger.hideCurrentSnackBar();
      });
    }
    super.dispose();
  }
}
