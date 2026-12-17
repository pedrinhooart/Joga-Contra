/** Menor PNG válido (1 × 1 pixel), para testes de envio de imagem. */
export const PNG_1X1 = Buffer.from(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
  'base64',
);

/**
 * Corpo do anúncio como o app atual envia: os campos de local que os testes
 * usam (nomeLocal, cidade, siglaEstado, bairro, endereco, latitude, longitude,
 * cep) viram o comprovante que GET /locais/detalhes devolveria para um
 * estabelecimento do Google Places. Place ID fictício e nenhuma chamada ao
 * Google. Import dinâmico: a configuração só é lida depois que cada teste
 * ajusta o ambiente.
 */
export async function comLocalGoogle(idUsuario: string, dados: Record<string, unknown>) {
  const { nomeLocal, cidade, siglaEstado, bairro, endereco, latitude, longitude, cep, ...jogo } = dados;
  const { gerarComprovante } = await import('../src/services/comprovante-local.js');
  const { randomUUID } = await import('node:crypto');
  const uf = String(siglaEstado ?? 'SP').trim().toUpperCase();
  const nomeCidade = String(cidade ?? 'São Paulo');
  const local = {
    placeId: `ChIJteste${randomUUID().replace(/-/g, '')}`,
    nome: String(nomeLocal ?? 'Arena de Teste'),
    endereco: String(endereco ?? `Rua de Teste, 100 - ${bairro ?? 'Centro'}, ${nomeCidade} - ${uf}, Brasil`),
    enderecoResumido: 'Rua de Teste, 100',
    bairro: (bairro as string | null | undefined) ?? null,
    cidade: nomeCidade,
    siglaEstado: uf,
    cep: (cep as string | null | undefined) ?? null,
    latitude: (latitude as number | null | undefined) ?? -23.55052,
    longitude: (longitude as number | null | undefined) ?? -46.633308,
  };
  return { ...jogo, comprovanteLocal: gerarComprovante(local, idUsuario) };
}
