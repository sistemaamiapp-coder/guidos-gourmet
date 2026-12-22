# Guido's Gourmet · Salgados & bolos de festa

Loja online da Guido's Gourmet: salgadinhos fritos na hora, tortas salgadas, bolos de aniversário e kits completos para festas. Cardápio com fotos, carrinho, checkout com entrega/retirada, cupons de desconto, acompanhamento de pedidos e painel administrativo com gestão total da loja.

Sistema irmão do Amor em Pedaços (mesma arquitetura, identidade visual e catálogo próprios).

## Acesso ao painel

- Endereço: `#/admin` (botão "Área do administrador" no rodapé do site)
- Senha inicial: `1234` — troque em **Configurações › Segurança** por qualquer senha de 4 a 64 caracteres (letras, números e símbolos)

## O que o painel oferece

- **Visão geral**: faturamento, pedidos, ticket médio, itens vendidos, gráfico da semana e mais vendidos
- **Pedidos**: quadro por status (novo → preparo → pronto → entrega → concluído), impressão de comanda
- **Cardápio**: criar, editar, pausar e excluir produtos, com tamanhos, adicionais, ofertas e destaque
- **Categorias**: criar, renomear e reordenar as seções da loja
- **Cupons**: percentual, valor fixo ou frete grátis, com validade, pedido mínimo e limite de uso
- **Relatórios**: período personalizável com exportação em CSV, Excel e PDF
- **Avaliações**: moderação dos comentários dos clientes
- **Mídias**: enviar vídeos e fotos para a seção Reels, com legenda, ordem, visibilidade e exclusão
- **Configurações**: identidade da loja, horários, entrega, pagamentos, segurança e backup dos dados

## Dados da loja (placeholders)

Telefone, WhatsApp, Instagram, chave Pix e endereço estão com dados de exemplo. Troque em **Configurações › Identidade da loja** — o site, os links de WhatsApp e a comanda impressa passam a usar os novos valores automaticamente.

O raio de entrega já funciona porque o seed traz a loja ancorada no Centro de São Paulo (`storeLat`/`storeLng` em `app.js`). Ao salvar um endereço novo, o painel refaz a busca no OpenStreetMap e recalcula o raio a partir dele.

## Banco online (Supabase)

Os pedidos, o cardápio e as avaliações ficam sincronizados na nuvem, então aparecem em qualquer aparelho — inclusive para o administrador. Se a conexão falhar, o site continua funcionando no modo local daquele navegador.

O banco é um projeto Supabase próprio desta loja, com tabelas e funções prefixadas em `gg_`, portanto nada se mistura com outras lojas.

Para ativar (uma única vez):

1. Entre em <https://supabase.com/dashboard> com a conta `werleyvenceslau17@gmail.com`.
2. Abra o projeto `guidos-gourmet` (reference ID `obrptfxagnzwhshgljjr` — é ele que forma o endereço da API, `https://obrptfxagnzwhshgljjr.supabase.co`).
3. Vá em **SQL Editor → New query**, cole todo o conteúdo de `scripts/gg-setup.sql` e clique em **Run**.
4. Abra o site, entre no painel com a senha `1234` e o cardápio inicial será publicado automaticamente na nuvem.

A senha é conferida no servidor, então vale para todos os aparelhos. Ela aceita de 4 a 64 caracteres de qualquer tipo; o campo tem um olho para conferir o que foi digitado.

## Reels da cozinha

A seção **Reels da cozinha** abre a página inicial, antes do cardápio, em um carrossel horizontal centralizado: toque em um cartão para assistir o vídeo (ou abrir a foto) em tela cheia. Novos vídeos e fotos entram preenchendo as laterais do item já existente. O painel, na aba **Mídias**, permite enviar arquivos direto do aparelho, escrever a legenda de cada item, reordenar, esconder da vitrine ou excluir.

- Formatos aceitos: MP4, WebM, JPG, PNG e WebP, até 19 MB por arquivo e 30 itens no total
- Fotos grandes são reduzidas no navegador antes do envio; vídeos ganham uma capa automática
- Os arquivos ficam no Supabase Storage (bucket `gg-media`) e a lista é sincronizada na nuvem

Para o envio pelo painel funcionar, rode `scripts/gg-setup.sql` de novo no projeto (pode executar mais de uma vez sem apagar dados): ele cria a tabela `gg_media_store`, o bucket `gg-media` e a função `gg_admin_save_media`. A exclusão de arquivos passa pela Storage API com uma política RLS restrita à pasta `guidos/` — o Supabase bloqueia `DELETE` direto nas tabelas de storage (erro 42501).

## Paleta

Vermelho `#da291c` / `#b21c10`, dourado `#ffc72c` / `#e6a817`, carvão `#27251f` sobre creme `#fff7e8`. Os tokens ficam em `:root` no `styles.css`; `theme.css` traz a camada visual da marca.

## Como publicar alterações

Qualquer alteração enviada para a branch `main` é publicada automaticamente pelo GitHub Pages. Basta fazer commit e `git push`.

## Tecnologia

Site estático (HTML, CSS e JavaScript puro), sem build, com banco online no Supabase para pedidos, cardápio, avaliações e mídias. O carrinho e os dados de contato do cliente ficam salvos no navegador. Fontes e bibliotecas são hospedadas localmente, então o site funciona offline após o primeiro acesso.
