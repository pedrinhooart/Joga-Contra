# Google Maps e Google Places API (New) no Joga Contra

Como ativar e manter a pesquisa de estabelecimentos (Google Places) e o mapa
(Maps SDK) usados no **local da partida**. O código já está pronto; faltam só
as credenciais e as configurações do Google Cloud descritas aqui. Nada neste
repositório ativa APIs pagas ou contém chaves.

## 1. Como funciona

```
App (Flutter) ── JWT ──> API Joga Contra ── X-Goog-Api-Key ──> Places API (New)
      │                         │
      │                         └── grava Place ID, endereço e coordenadas no MySQL
      └── Maps SDK for Android (só exibe o mapa do local escolhido)
      └── "Abrir no Google Maps": link público, sem chave
```

- **O local da partida só pode ser um estabelecimento do Google Places.** Não
  existe cadastro manual, endereço digitado, coordenada livre nem ponto
  marcado no mapa. A API recusa os campos de local enviados pelo app
  (`LOCAL_MANUAL`) e só aceita o `comprovanteLocal`: um token assinado pela
  própria API (HMAC com chave derivada do `JWT_SECRET`) quando ela confere o
  estabelecimento em Place Details. O comprovante vale 24 h e só para o
  capitão que fez a pesquisa.
- **A chave do Places fica só no servidor** (`GOOGLE_PLACES_API_KEY`). O app
  nunca chama o Google Places diretamente.
- O mapa no app usa outra chave, **restrita ao aplicativo Android**.
- Anúncios antigos, de antes desta integração, continuam válidos e visíveis
  (sem Place ID). Ao editar um deles, o local atual é mantido até o capitão
  trocá-lo por um estabelecimento do Google.

### Endpoints da API (todos exigem login)

| Rota | Google | Uso |
|---|---|---|
| `GET /api/locais/sugestoes?texto=&sessao=&lat=&lng=` | Autocomplete (New), com token de sessão | Sugestões enquanto o capitão digita (mín. 3 letras, espera de 400 ms no app) |
| `GET /api/locais/pesquisa?texto=&lat=&lng=` | Text Search (New) | Pesquisa por nome, endereço, cidade ou região. Quando o texto é uma região (cidade, bairro, endereço), faz uma segunda busca por "quadras e campos esportivos" dentro dela |
| `GET /api/locais/proximos?lat=&lng=` | Nearby Search (New) | "Perto de mim" (raio padrão de 10 km) |
| `GET /api/locais/detalhes/:placeId?sessao=` | Place Details (New) | Confere o estabelecimento e devolve `{ local, comprovante }`. Encerra a sessão do Autocomplete |

`lat`/`lng` são opcionais e só existem quando o capitão toca em "Perto de
mim": o GPS nunca é obrigatório.

## 2. Google Cloud: passo a passo

> Faturamento e APIs pagas são decisões do responsável pelo projeto. Siga os
> passos abaixo só depois de definir o orçamento (seção 5).

1. **Projeto**: em <https://console.cloud.google.com>, crie um projeto (ex.:
   `joga-contra`) ou use o do Firebase, se preferir centralizar.
2. **Faturamento**: *Billing* → vincule uma conta de faturamento ao projeto. A
   Google Maps Platform exige faturamento ativo, mesmo dentro da cota gratuita.
3. **APIs** (*APIs & Services → Library*), ative somente:
   - **Places API (New)** (`places.googleapis.com`). Não ative a "Places API"
     antiga: o backend usa apenas a nova.
   - **Maps SDK for Android**.
   - **Maps SDK for iOS**: só quando existir o app iOS (seção 3.3).
4. **Orçamento e alertas**: ver a seção 5 antes de liberar o uso.

## 3. Chaves e restrições

Crie **uma chave por uso** em *APIs & Services → Credentials → Create
credentials → API key*. Nunca use uma chave sem restrição nem a mesma chave
para tudo.

### 3.1 Chave do servidor: `GOOGLE_PLACES_API_KEY`

| Restrição | Valor |
|---|---|
| *Application restrictions* | **IP addresses**: o IP público do servidor da API (produção). Em desenvolvimento, uma chave separada restrita ao IP público da sua rede |
| *API restrictions* | **Restrict key** → apenas **Places API (New)** |

Onde configurar: **somente** no `backend/.env` (fora do Git), ou no gerenciador
de segredos do servidor de produção:

```
GOOGLE_PLACES_API_KEY=<chave do servidor>
```

Reinicie a API depois de alterar o `.env`. Sem a chave, as rotas de locais
respondem `503 GOOGLE_PLACES_DESATIVADO` e **não é possível publicar
anúncios novos** (por regra, não existe local sem estabelecimento do Google).

A chave vai no cabeçalho `X-Goog-Api-Key` (nunca na URL), não aparece nas
respostas da API e é substituída por `[chave]` em qualquer log.

### 3.2 Chave do app Android: `MAPS_API_KEY`

| Restrição | Valor |
|---|---|
| *Application restrictions* | **Android apps**: pacote `com.jogacontra.joga_contra` + impressão digital **SHA-1** de cada certificado (debug, upload/release e a chave de assinatura do Play App Signing, se usar a Play Store) |
| *API restrictions* | **Restrict key** → apenas **Maps SDK for Android** |

SHA-1 do certificado de debug:

```powershell
cd android
.\gradlew signingReport
# ou
keytool -list -v -keystore "$env:USERPROFILE\.android\debug.keystore" -alias androiddebugkey -storepass android -keypass android
```

Na Play Store, copie também o SHA-1 em *Play Console → Configuração → Integridade
do app → Assinatura de apps*.

Onde configurar (nunca nos arquivos versionados):

- `android/local.properties` (já ignorado pelo Git):
  ```
  MAPS_API_KEY=<chave do app Android>
  ```
- ou a variável de ambiente `MAPS_API_KEY` na máquina ou no CI que gera o APK.

O `android/app/build.gradle.kts` lê esse valor e o injeta no
`AndroidManifest.xml` (`com.google.android.geo.API_KEY`). Sem ele o app
compila normalmente.

**Ligar o mapa no app**: o mapa só é desenhado com
`GOOGLE_MAPS_ATIVO=true`. Os arquivos `config/*.json` trazem `false` (sem chave
configurada, o lugar do mapa mostra um aviso neutro e o botão "Abrir no Google
Maps" continua funcionando). Depois de configurar a chave:

```powershell
flutter run --dart-define-from-file=config/celular.json --dart-define=GOOGLE_MAPS_ATIVO=true
```

ou troque `GOOGLE_MAPS_ATIVO` para `true` no JSON usado no build. A flag não é
segredo; a chave continua fora do Git.

### 3.3 iOS (quando o app iOS existir)

O projeto ainda não tem a pasta `ios/`. Ao criá-la:

1. Ative **Maps SDK for iOS** e crie uma chave com restrição **iOS apps**
   (bundle ID do app) e *API restriction* apenas para Maps SDK for iOS.
2. Guarde a chave num `.xcconfig` fora do Git e leia em
   `AppDelegate.swift` com `GMSServices.provideAPIKey(...)`.
3. Adicione `NSLocationWhenInUseUsageDescription` ao `Info.plist` (texto
   explicando o "Perto de mim").

## 4. Variáveis de ambiente (backend)

| Variável | Padrão | Descrição |
|---|---|---|
| `GOOGLE_PLACES_API_KEY` | vazia | Chave do servidor (seção 3.1). Vazia = pesquisa desativada (`503 GOOGLE_PLACES_DESATIVADO`) |
| `GOOGLE_PLACES_LIMITE_DIARIO` | `1000` | Máximo de chamadas ao Google por dia (UTC), somando todas as rotas. Ao atingir: `503 GOOGLE_PLACES_LIMITE`. Avisos no log em 80% e 100% |
| `GOOGLE_PLACES_TIPOS_PROXIMOS` | `sports_complex,stadium,athletic_field,sports_club` | Tipos do Google usados em "Perto de mim" |
| `GOOGLE_PLACES_RAIO_PROXIMOS_M` | `10000` | Raio de "Perto de mim", em metros (500 a 50000) |
| `GOOGLE_PLACES_DIAS_COORDENADAS` | `30` | Dias até apagar latitude e longitude vindas do Google (1 a 30; ver seção 6) |

O contador diário fica em memória: com mais de uma instância da API, cada uma
tem o seu. A cota do Google Cloud (seção 5) é o limite que vale de fato.

## 5. Custos, cotas e monitoramento

Chamadas que o backend faz e campos pedidos (*field mask*):

| Rota | Chamada ao Google | Campos |
|---|---|---|
| sugestões | Autocomplete (New) com `sessionToken` | `placeId`, texto, `structuredFormat`, `types`, `distanceMeters` |
| pesquisa | Text Search (New); **2 chamadas** quando o texto é uma região | `id`, `displayName`, `shortFormattedAddress`, `formattedAddress`, `addressComponents`, `location`, `types`, `businessStatus` |
| próximos | Nearby Search (New) | os mesmos |
| detalhes | Place Details (New) com o mesmo `sessionToken` das sugestões | os mesmos |

O valor de cada chamada depende da faixa (SKU) definida pelos campos pedidos.
`displayName` e `businessStatus` ficam numa faixa acima da básica. Confira os
preços vigentes em <https://developers.google.com/maps/billing-and-pricing/pricing>
antes de ativar; eles mudam com o tempo.

Controles já implementados:

- espera de 400 ms e mínimo de 3 letras antes de sugerir;
- token de sessão: sugestões + detalhes do escolhido formam uma sessão do
  Autocomplete; o app gera um token novo depois de cada detalhe;
- na mesma tela, o mesmo texto ou o mesmo estabelecimento não é consultado
  duas vezes; detalhes do mesmo Place ID em paralelo viram uma chamada só;
- limite por capitão (15 min): 300 sugestões e 90 das demais rotas;
- limite diário da API (`GOOGLE_PLACES_LIMITE_DIARIO`).

Configure também no Google Cloud (recomendado antes de liberar):

1. **Orçamento**: *Billing → Budgets & alerts → Create budget* para o projeto,
   com alertas por e-mail em 50%, 90% e 100%. **O orçamento só avisa, não
   bloqueia.**
2. **Cota diária (bloqueio de verdade)**: *APIs & Services → Places API (New)
   → Quotas & system limits*: reduza os pedidos por dia de cada método
   (Autocomplete, Text Search, Nearby Search, Place Details) para um valor
   compatível com o orçamento. Faça o mesmo em Maps SDK for Android (map
   loads), se quiser.
3. **Monitoramento**: *APIs & Services → Dashboard* (tráfego, erros e latência
   por método) e *Google Maps Platform → Metrics*. Na API, os avisos de 80% e
   100% do limite diário e os erros do Google aparecem no log com o prefixo
   `Google Places`.

## 6. Termos de uso e o que é guardado

Regras da Google Maps Platform aplicadas (confira a versão vigente dos Termos
e das *Service Specific Terms* do Places):

| Dado | Guardado | Por quê |
|---|---|---|
| Place ID (`google_place_id`) | Sem prazo | O Google permite guardar Place IDs |
| Latitude e longitude | **Até 30 dias** depois da consulta (`data_local_google`) | Cache temporário permitido. A rotina `expurgarCoordenadasGoogle` (a cada hora) apaga lat/lng de anúncios e partidas mais antigos que `GOOGLE_PLACES_DIAS_COORDENADAS`. Depois disso o mapa some e "Abrir no Google Maps" continua funcionando pelo Place ID |
| Nome, endereço, bairro, cidade, UF e CEP | No registro do anúncio e da partida | Fazem parte do combinado entre os times e do histórico. **Ponto de atenção:** é conteúdo do Google guardado além de 30 dias; valide com o jurídico ou, se necessário, troque por uma rotina que reconsulte os detalhes pelo Place ID |

- Não existe tabela compartilhada de estabelecimentos: seria um cache de dados
  do Google, que os termos não permitem.
- Atribuição: listas sem mapa mostram "Resultados do Google Maps"; telas com
  dados do local mostram "Dados do local: Google Maps"; o mapa traz o logotipo
  do Google.

## 7. Testar a integração real

1. Configure `GOOGLE_PLACES_API_KEY` no `backend/.env` e reinicie a API.
2. Com um token de login (`POST /api/auth/login`):
   ```powershell
   curl.exe -H "Authorization: Bearer <token>" "http://localhost:3000/api/locais/pesquisa?texto=quadra%20society%20campinas"
   ```
   Deve voltar `resultados` com `placeId`. Copie um `placeId` e confira:
   ```powershell
   curl.exe -H "Authorization: Bearer <token>" "http://localhost:3000/api/locais/detalhes/<placeId>"
   ```
3. No app (com a chave Android e `GOOGLE_MAPS_ATIVO=true`): *Anunciar jogo →
   Local da partida → pesquisar → escolher → conferir o mapa → Usar este local
   → Publicar*. No MySQL:
   ```sql
   SELECT nome_local, cidade, sigla_estado, cep, google_place_id, latitude, longitude, data_local_google
     FROM anuncios_partidas ORDER BY data_criacao DESC LIMIT 1;
   ```
4. Testes do app com a API de verdade (publicam anúncios):
   ```powershell
   flutter test test/integracao_api_test.dart --dart-define=API_TESTE_URL=http://127.0.0.1:3000/api --dart-define=PLACE_ID_TESTE=<placeId>
   ```
   Sem `PLACE_ID_TESTE`, esses testes são pulados. Os testes do backend
   (`npm test`) não chamam o Google: usam o serviço simulado e comprovantes
   gerados no próprio teste.

## 8. Erros e diagnóstico

| Código (HTTP) | Quando | O que fazer |
|---|---|---|
| `GOOGLE_PLACES_DESATIVADO` (503) | Sem `GOOGLE_PLACES_API_KEY` | Configurar a chave (3.1) |
| `GOOGLE_PLACES_INDISPONIVEL` (503) | Google fora do ar, tempo esgotado (8 s) ou chave recusada | Ver o log `Google Places (...)`. **403**: confira a restrição de IP, se a Places API (New) está ativa e se o faturamento está vinculado |
| `GOOGLE_PLACES_LIMITE` (503) | Limite diário da API atingido | Aguardar o dia seguinte (UTC) ou ajustar `GOOGLE_PLACES_LIMITE_DIARIO` dentro do orçamento |
| `LOCAL_INVALIDO` (422) | O resultado não é um estabelecimento utilizável (fechado definitivamente, fora do Brasil, sem cidade/UF, sem endereço) | O app avisa e o capitão escolhe outro |
| `LOCAL_NAO_ENCONTRADO` (404) | Place ID inexistente | Pesquisar de novo |
| `LOCAL_OBRIGATORIO` (400) | Publicar sem `comprovanteLocal` | Escolher o local na pesquisa |
| `LOCAL_MANUAL` (400) | Corpo com `nomeLocal`, `endereco`, `latitude`... (app desatualizado) | Atualizar o app |
| `LOCAL_INVALIDO` / `LOCAL_EXPIRADO` (400) | Comprovante adulterado, de outro capitão ou com mais de 24 h | Selecionar o local de novo |

No app, "Perto de mim" trata localização desligada, permissão negada, negada
de vez (botão para as configurações) e falha do GPS. Em todos os casos a
pesquisa por nome ou endereço continua disponível.

## 9. Checklist de ativação

- [ ] Projeto e faturamento no Google Cloud
- [ ] Places API (New) e Maps SDK for Android ativadas (nada além disso)
- [ ] Orçamento com alertas e cotas diárias definidas
- [ ] Chave do servidor restrita (IP + Places API (New)) no `backend/.env` de cada ambiente
- [ ] Chave Android restrita (pacote + SHA-1 de debug, release e Play) em `android/local.properties` ou `MAPS_API_KEY`
- [ ] Build com `GOOGLE_MAPS_ATIVO=true`
- [ ] Teste da seção 7 feito em homologação
- [ ] Decisão sobre a retenção de nome e endereço (seção 6)
