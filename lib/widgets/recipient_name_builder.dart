import 'package:dtservices/services/recipient_name_service.dart';
import 'package:material_ui/material_ui.dart';

/// Construit l'affichage du nom d'un destinataire, sur sa propre ligne, quand
/// on en connaît un. Tant que le serveur n'a pas répondu (5 s au plus), et
/// quand aucun nom n'est connu, il ne construit **rien** : pas de ligne vide,
/// pas de séparateur orphelin.
///
/// Le nom donné par le serveur (abonné inscrit qui en a un) passe avant celui
/// du répertoire, qui ne sert que de secours (voir
/// [RecipientNameService.displayName]) : on montre ce que l'abonné a déclaré,
/// pas ce que le téléphone en a retenu. On attend la réponse avant d'afficher
/// quoi que ce soit, pour ne pas montrer un nom puis le changer sous les yeux
/// de quelqu'un qui s'apprête à payer.
///
/// [onResolved] reçoit le résultat (même `null`) dès qu'il est connu : l'écran
/// le garde pour le reçu, qu'il ne faut pas refaire dépendre du réseau au
/// moment du succès.
class RecipientNameBuilder extends StatefulWidget {
  final String number;
  final Widget Function(BuildContext context, String name) builder;
  final void Function(String? name)? onResolved;

  const RecipientNameBuilder({
    super.key,
    required this.number,
    required this.builder,
    this.onResolved,
  });

  @override
  State<RecipientNameBuilder> createState() => _RecipientNameBuilderState();
}

class _RecipientNameBuilderState extends State<RecipientNameBuilder> {
  String? _name;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(RecipientNameBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.number != widget.number) {
      _name = null;
      widget.onResolved?.call(null);
      _load();
    }
  }

  Future<void> _load() async {
    final number = widget.number;
    final name = await RecipientNameService.displayName(number);
    if (!mounted || number != widget.number) return;
    widget.onResolved?.call(name);
    setState(() => _name = name);
  }

  @override
  Widget build(BuildContext context) {
    final name = _name;
    if (name == null) return const SizedBox.shrink();
    return widget.builder(context, name);
  }
}
