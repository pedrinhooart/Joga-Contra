import { createApp } from './app.js';
import { checkDatabase, pool } from './config/db.js';
import { motivoEmailIndisponivel } from './config/email.js';
import { env } from './config/env.js';
import { agendarEncerramentos } from './services/encerramento.js';
import { agendarLembretes } from './services/lembretes.js';
import { googlePlaces } from './services/google-places.js';
import { agendarFilaPush, enviadorPush } from './services/push.js';
import { agendarRotinas } from './services/rotinas.js';

const app = createApp();

const server = app.listen(env.PORT, env.HOST, async () => {
  console.log(`API ouvindo em http://${env.HOST}:${env.PORT}`);
  try {
    console.log(`MySQL conectado ao banco ${await checkDatabase()}.`);
  } catch {
    console.error('MySQL indisponível; /api/health/db indicará o problema.');
  }
  const semEmail = motivoEmailIndisponivel();
  console.log(
    semEmail
      ? `E-mail de recuperação de senha desligado (${semEmail}).`
      : `E-mail de recuperação de senha: ${env.EMAIL_PROVEDOR}.`,
  );
  console.log(
    env.ENCERRAMENTO_AUTOMATICO === 'true'
      ? 'Encerramento automático das partidas: ligado (início + duração, a cada minuto).'
      : 'Encerramento automático das partidas: DESLIGADO (ENCERRAMENTO_AUTOMATICO=false).',
  );
  console.log(
    enviadorPush()
      ? 'Push (Firebase Cloud Messaging): ligado.'
      : 'Push desligado (FIREBASE_CREDENCIAIS não configurada); as notificações internas continuam.',
  );
  // Só o estado; a chave nunca vai para o log.
  console.log(
    googlePlaces.ativo
      ? `Google Places (local da partida): ligado, até ${env.GOOGLE_PLACES_LIMITE_DIARIO} chamadas por dia.`
      : 'Google Places DESLIGADO (GOOGLE_PLACES_API_KEY não configurada): a pesquisa de locais responde 503 e não é possível publicar anúncios novos.',
  );
});

const rotinas = agendarRotinas();
const filaPush = agendarFilaPush();
const lembretes = agendarLembretes();
// Partidas confirmadas: concluídas em início + duração (a cada minuto).
const encerramentos = env.ENCERRAMENTO_AUTOMATICO === 'true' ? agendarEncerramentos() : undefined;

for (const sinal of ['SIGINT', 'SIGTERM']) {
  process.on(sinal, () => {
    clearInterval(rotinas);
    clearInterval(filaPush);
    clearInterval(lembretes);
    clearInterval(encerramentos);
    server.close(() => pool.end().finally(() => process.exit(0)));
  });
}
