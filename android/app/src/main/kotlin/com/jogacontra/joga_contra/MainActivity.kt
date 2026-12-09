package com.jogacontra.joga_contra

import android.app.NotificationChannel
import android.app.NotificationManager
import android.os.Build
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        criarCanalDeAvisos()
    }

    /**
     * Canais das notificações push (Android 8+). Os ids são enviados pelo
     * backend (CANAL_ANDROID e CANAL_ANDROID_GERAL em
     * backend/src/services/push.ts); "joga_contra_avisos" também é o canal
     * padrão do Firebase no AndroidManifest.xml. Criar de novo não muda nada
     * (a pessoa pode ajustar cada canal nas configurações do Android).
     */
    private fun criarCanalDeAvisos() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val gerenciador = getSystemService(NotificationManager::class.java)
        // Alerta na tela: o que pede resposta rápida.
        gerenciador.createNotificationChannel(
            NotificationChannel(
                "joga_contra_avisos",
                "Avisos do Joga Contra",
                NotificationManager.IMPORTANCE_HIGH,
            ).apply {
                description = "Desafios, jogos confirmados, cancelamentos, mensagens e lembretes perto do jogo."
            },
        )
        // Sem alerta destacado: lembrete da véspera, anúncio expirando, avaliação e avisos gerais.
        gerenciador.createNotificationChannel(
            NotificationChannel(
                "joga_contra_geral",
                "Avisos gerais do Joga Contra",
                NotificationManager.IMPORTANCE_DEFAULT,
            ).apply {
                description = "Lembrete na véspera do jogo, anúncio expirando, avaliações e avisos gerais."
            },
        )
    }
}
