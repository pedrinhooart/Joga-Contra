import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/local_esportivo.dart';
import '../theme/app_theme.dart';

/// O mapa só aparece em builds com a chave do Maps SDK configurada
/// (`--dart-define=GOOGLE_MAPS_ATIVO=true`; ver docs/GOOGLE_MAPS_PLACES.md).
/// Sem ela, um quadro neutro ocupa o lugar e "Abrir no Google Maps" continua
/// funcionando (o link não usa chave).
const mapaAtivo = bool.fromEnvironment('GOOGLE_MAPS_ATIVO');

/// Mapa somente para visualização: marcador fixo nas coordenadas do Google
/// Places, com zoom e arraste. Não escolhe pontos, não arrasta o marcador e
/// não mostra a posição do usuário.
class MapaLocal extends StatelessWidget {
  const MapaLocal({
    super.key,
    required this.coordenadas,
    required this.nome,
    this.altura = 190,
  });

  final Coordenadas coordenadas;
  final String nome;
  final double altura;

  @override
  Widget build(BuildContext context) {
    final suportado =
        !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.iOS);
    final ponto = LatLng(coordenadas.latitude, coordenadas.longitude);
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: SizedBox(
        height: altura,
        width: double.infinity,
        child: !mapaAtivo || !suportado
            ? const _SemMapa()
            : GoogleMap(
                // Novo local, nova câmera.
                key: ValueKey('${ponto.latitude},${ponto.longitude}'),
                initialCameraPosition: CameraPosition(target: ponto, zoom: 16),
                markers: {
                  Marker(
                    markerId: const MarkerId('local'),
                    position: ponto,
                    draggable: false,
                    infoWindow: InfoWindow(title: nome),
                  ),
                },
                // Visualização apenas: nada de toque para marcar pontos.
                onTap: null,
                onLongPress: null,
                zoomGesturesEnabled: true,
                scrollGesturesEnabled: true,
                zoomControlsEnabled: true,
                rotateGesturesEnabled: false,
                tiltGesturesEnabled: false,
                myLocationEnabled: false,
                myLocationButtonEnabled: false,
                mapToolbarEnabled: false,
                compassEnabled: false,
                // Dentro de telas com rolagem, o arraste fica com o mapa.
                gestureRecognizers: {
                  Factory<OneSequenceGestureRecognizer>(
                    EagerGestureRecognizer.new,
                  ),
                },
              ),
      ),
    );
  }
}

class _SemMapa extends StatelessWidget {
  const _SemMapa();

  @override
  Widget build(BuildContext context) => Container(
    color: const Color(0xFFEAF4E8),
    padding: const EdgeInsets.all(16),
    child: const Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(Icons.map_outlined, color: AppColors.green, size: 30),
        SizedBox(height: 8),
        Text(
          'Mapa indisponível nesta versão do aplicativo.\n'
          'Use "Abrir no Google Maps" para ver a localização.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 11, color: AppColors.muted, height: 1.4),
        ),
      ],
    ),
  );
}

/// Link universal do Google Maps (não usa chave de API). Com Place ID, abre o
/// próprio estabelecimento; nos anúncios antigos, pesquisa o endereço.
Uri linkGoogleMaps(LocalDaPartida local) {
  final String consulta;
  if (local.googlePlaceId == null && local.coordenadas != null) {
    final c = local.coordenadas!;
    consulta =
        '${c.latitude.toStringAsFixed(6)},${c.longitude.toStringAsFixed(6)}';
  } else {
    consulta = [
      local.nome,
      local.endereco ?? local.cidadeUf,
    ].where((p) => p.trim().isNotEmpty).join(', ');
  }
  return Uri.https('www.google.com', '/maps/search/', {
    'api': '1',
    'query': consulta,
    if (local.googlePlaceId != null) 'query_place_id': local.googlePlaceId!,
  });
}

/// Abre no aplicativo Google Maps, se instalado; senão, no navegador.
Future<void> abrirNoGoogleMaps(
  BuildContext context,
  LocalDaPartida local,
) async {
  final mensageiro = ScaffoldMessenger.maybeOf(context);
  var abriu = false;
  try {
    abriu = await launchUrl(
      linkGoogleMaps(local),
      mode: LaunchMode.externalApplication,
    );
  } catch (_) {
    abriu = false;
  }
  if (!abriu) {
    mensageiro?.showSnackBar(
      const SnackBar(
        content: Text('Não foi possível abrir o Google Maps neste aparelho.'),
      ),
    );
  }
}

/// Texto do local para as linhas de informação: nome, endereço completo,
/// cidade/UF e CEP.
String descricaoDoLocal(LocalDaPartida local) {
  final endereco = local.endereco?.trim();
  return [
    [local.nome, ?local.bairro].join(' · '),
    if (endereco != null && endereco.isNotEmpty) endereco,
    // O endereço do Google já traz cidade e UF; nos antigos, nem sempre.
    if (endereco == null || !endereco.contains(local.siglaEstado))
      local.cidadeUf,
    if (local.cep != null && !(endereco?.contains(local.cep!) ?? false))
      'CEP ${local.cep}',
  ].join('\n');
}

/// Mapa do local (quando houver coordenadas) e o botão "Abrir no Google
/// Maps". Usa só os dados gravados no anúncio ou na partida.
class LocalNoMapa extends StatelessWidget {
  const LocalNoMapa(this.local, {super.key});
  final LocalDaPartida local;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (local.coordenadas != null) ...[
        MapaLocal(coordenadas: local.coordenadas!, nome: local.nome),
        const SizedBox(height: 8),
      ],
      OutlinedButton.icon(
        onPressed: () => abrirNoGoogleMaps(context, local),
        icon: const Icon(Icons.map_outlined, size: 17),
        label: const Text(
          'Abrir no Google Maps',
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
        ),
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.forest,
          side: const BorderSide(color: AppColors.border),
          padding: const EdgeInsets.symmetric(vertical: 11),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
        ),
      ),
      if (local.doGoogle)
        const Padding(
          padding: EdgeInsets.only(top: 6),
          child: Text(
            'Dados do local: Google Maps',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 10, color: AppColors.muted),
          ),
        ),
    ],
  );
}
