# Pendências — CRM Fortaleza Move

Atualizado em 19/11/2026 (horário de Brasília). Lista única do que falta. Ao concluir um item, marcar com [x]
e a data; ao surgir um novo, acrescentar na seção certa. Detalhes técnicos de cada item estão no arquivo-mestre
(`PROJETO-crm-fortaleza-move.md`) e no `CLAUDE.md`.

## 05/12/2026 — publicação e conexão do WhatsApp
- [x] 05/12: publicação falhava quando o servidor trazia arquivos sem leitura para o usuário do programa; a imagem agora garante a leitura (CRM e API). Ensaiar a imagem em um contêiner separado antes de publicar.
- [x] 05/12: WhatsApp em "Reconectando…": a versão do WhatsApp Web passa a ser pedida primeiro ao próprio WhatsApp; a versão embutida na biblioteca não é mais usada como se fosse atual.
- [ ] CRM avisar a equipe (notificação) quando o WhatsApp ficar muito tempo sem conectar.

## 26/11/2026 — reserva por demora e informações oficiais (2.1.0-rc.12)
- [x] 26/11: se o Flash passar de 25 s ou a rede cair, a resposta sai pelo Flash-Lite (antes a reserva só cobria erro devolvido pelo serviço).
- [x] 26/11: informações oficiais da IA preenchidas no servidor com as respostas do dono (só Goiatuba no começo, ainda sem operar, equipe das 8h às 19h, sem link do app, dinheiro/cartão/Pix). Texto anterior em `data/informacoes-ia-antes-2026-11-26.json`.
- [ ] DONO: dias de atendimento, preços e o que o Clube de Vantagens oferece.

## 26/11/2026 — qualidade do atendimento da IA e menu em lista (2.1.0-rc.11)
- [x] 26/11: escolha automática do modelo corrigida. As 134 análises de 10 a 26/11 usaram o flash-lite; a causa provável é um nome sem versão numérica (família "omni") passando na frente (a lista da chave não foi conferida). Agora: respostas ao cliente no Flash, análise e mídia no Lite, e se o Flash falhar (cota, fora do ar) cai no Lite. O log mostra o modelo de cada resposta.
- [x] 26/11: instruções da IA sem a cidade errada ("Fortaleza" é só a marca) e com orientações de conversa mais natural; filtros de segurança iguais.
- [x] 26/11: após receber arquivo não identificado, não pede mais um documento específico (podia ser o que acabou de chegar); fim do texto "item(ns)".
- [x] 26/11: menu em lista de toque (botão "Menu"), nativo, sem pacote novo. **Vem desligado.** Opções em Configurações → Modelos de Comunicação: texto / só número de teste / todos. Erro no envio cai para texto.
- [ ] DONO: testar o menu em lista com um segundo número (modo "só número de teste"). O WhatsApp pode aceitar e esconder a mensagem sem avisar o CRM; só ligar para todos depois de ver no celular (Android e, se der, iPhone).
- [ ] DONO: informações oficiais reais (cidades e serviços, horários, como pedir, link do app, pagamento/preço, requisitos de motorista e Clube). Hoje os textos são quase só instruções; sem fatos a IA encaminha para a equipe.

## 26/11/2026 — triagem do radar do XDR e endurecimento (2.1.0-rc.10)
- [x] 26/11: `createDecipheriv` do AES-GCM agora declara `authTagLength: 16` (persist.js, protegidos.js, documentos/cifra.js x3) e na API (`dois-fatores.ts`). Os dados já usavam tag de 16 bytes: é só endurecimento (recusa tag truncada). `npm test` 246/246; teste do 2FA da API 6/6.
- [x] 26/11: `.gitleaks.toml` na raiz do monorepo (PR #74) com as exceções conferidas (chave falsa dos testes, nome de algoritmo, chave publicável do Supabase, `.env.example`). Os 13 avisos `gcp-api-key` continuam de propósito.
- [ ] DONO: restringir no Google Cloud as chaves de API do Firebase/Maps (`infra/firebase-apps.b64`, `infra/mapas.b64`): por aplicativo (pacote/SHA-1) e só as APIs usadas. Chave de cliente do Firebase não é segredo, mas sem restrição qualquer um pode gastar a cota.
- [ ] Workflows do GitHub Actions: 16 avisos `run-shell-injection` e 59 `mutable-action-tag`. Risco real baixo (só quem tem escrita no repositório controla o contexto), mas mexer nos workflows de APK sem rodá-los pode quebrar a entrega: fazer em lote com teste dos workflows.
- [ ] Servidor: rodar `sudo bash /opt/fortaleza/endurecer-servidor.sh` (kernel, protocolos raros, aviso legal, LogLevel do SSH) e atualizar o `docker-ce` em horário de pouco movimento (reinicia todos os contêineres por alguns segundos).
- [ ] App da Central (APK): minSdk 24, CBC/PKCS5, SHA-1, Random inseguro, armazenamento externo: vêm de bibliotecas do Flutter; só mudam com atualização das dependências e novo APK.
- Aceitos de propósito: CSP `unsafe-inline` e COEP ausente nos apps Flutter (central e comércio); glob/minimatch só no build.

## INTEGRAÇÃO CRM → Central (Fortaleza Mov) — motorista aprovado vira cadastro apto na plataforma

**Objetivo (pedido do dono, 20/11):** ao aprovar um motorista no CRM, o cadastro cai automaticamente na Central já aprovado e apto; o motorista entra no app com o e-mail que informou, recebe código, cria a senha e usa.

**Como a Central funciona (investigado 20/11):** backend `fm-api` (apps/backend, NestJS + Prisma/Postgres), porta 3333, no mesmo VPS. Endpoint pronto: `POST /admin/drivers` (@Roles ADMIN) — cria **User (login) + Driver + Vehicle, já aprovado** (`aprovar:true` por padrão). Login do motorista é por **e-mail + OTP** (`/auth/otp/request` + `/auth/otp/verify`) e tem passo de criar senha. Campos exigidos pelo endpoint: name, phone (+55), email(opcional), cpf, birthDate, cnhNumber(11), cnhCategory(enum), cnhExpiresAt, pixKey(opcional), vehicle{plate,brand,model,year,color}, praca(cidade), aprovar.

**Decisões aprovadas pelo dono:**
- Autenticação do CRM na Central: **chave de integração própria** na Central (não usa login de admin).
- Gatilho: **SEMPRE MANUAL** (decisão do dono, 20/11). O cadastro só vai para a Central quando o dono aprovar no CRM
  (situação "Aprovado") e clicar em "Enviar para a Central". **Não haverá disparo automático** — nunca vai sem decisão humana.
- Cidade de atuação: na hora de enviar, o CRM **mostra a lista de cidades abertas na Central** e o dono **escolhe** para
  qual cidade o motorista vai. A cidade do comprovante de residência é **pré-selecionada** como sugestão, mas quem decide é o dono.
  Assim acompanha as cidades que o dono abre na Central ("adicionar cidade") sem mexer em código.
- Fotos dos documentos: começar **só com os dados**; fotos ficam no CRM.
- E-mail: a IA pede o e-mail do motorista junto com os documentos e guarda no campo `email`.

**FEITO (20/11, commit 0d61470):** campos novos no cadastro de motorista do CRM (email, cpf, data_nascimento, cnh_numero, veiculo_marca/modelo/ano/cor) — colunas criadas no banco. IA preenche sozinha email, data_nascimento e veículo estruturado (marca/modelo/ano/cor) e **pede o e-mail**. CPF e número da CNH NÃO entram na IA (são mascarados de propósito).

**PRÓXIMOS PASSOS (fazer com o dono acordado):**
1. [x] 20/11 Extração **server-side segura** de CPF, número da CNH e **RG** (commit 05c2aba): lidos do texto completo do documento no servidor, gravados direto no cadastro do motorista vinculado; NUNCA vão para a IA (Gemini só vê o texto mascarado) nem para logs. CPF validado pelo dígito verificador.
2. [x] 20/11 Chave de integração no fm-api: endpoint `POST /api/integracao/motoristas` protegido por `CRM_INTEGRACAO_TOKEN` (header `x-integracao-token`), @Public ao login, cria o motorista APROVADO (commit 1a2df94). Testado: sem chave=401, com chave cria 201.
3. [x] 20/11 Cidade/praça resolvida: Goiatuba já existe como **cidade padrão** na Central (código `goiatuba`). Endpoint `GET /api/integracao/pracas` lista as cidades abertas; no envio o CRM mostra a lista e o dono escolhe (pré-seleciona a cidade de residência). Commit fm-api 083fa74 / CRM 7db4313.
4. [x] 20/11 Botão **"Enviar para a Central"** no CRM (ficha do motorista, só admin, com confirmação) → `POST /motoristas/:id/enviar-central` → chama a Central via `CENTRAL_API_URL` (http://fm-api:3333/api). Commit 894c7a5.
5. [x] 20/11 Testado de ponta a ponta com dados FICTÍCIOS (CRM→fm-api): criou motorista APROVADO (HTTP 201) e o teste foi apagado. Dedup de CPF/CNH/e-mail funciona (409).
6. [x] 20/11 Disparo automático **DESCARTADO** por decisão do dono — fica sempre manual (aprovar + enviar). Falta ainda: **backfill** dos já aprovados (quando houver).
7. [ ] Avisar o motorista (mensagem) com as instruções de login por e-mail.

## 0. Publicação 2.1.0-rc.1 (13/11/2026, feita no Render; hoje o CRM roda no VPS)

- [x] 13/11 Merge `etapa2 → main` nos dois repositórios, deploy manual, 7 migrações aplicadas, bucket privado `crm-documentos`,
      cópia do cofre antes (`cofre.copia_pre_publicacao`). Rotas sem login → 401; setup fechado. (registro antigo apagado na limpeza do Render).
- [ ] Chaves `FM_DOCS_KEY`, `FM_DADOS_KEY` e `DOCS_SUPABASE_KEY`: já estão no `crm.env` do VPS (conferido em 16/11). Falta o dono
      guardar as duas primeiras no cofre de senhas.
- [ ] Depois das chaves: abrir `/api/admin/saude` logado e conferir `prova: "ok"` (Claude confere o log).
- [ ] Dono: testes reais do `docs/ROTEIRO-TESTES-REAIS.md` (WhatsApp, áudio, documento fictício, IA, notificações). Nenhum feito ainda.
- [x] 13/11 2.1.0-rc.2 no ar (commit e1dc4d8): "Contato pessoal (sem IA)" para família/amigos; regras de conversa informal e
      pergunta inesperada; barreira que impede a IA de confirmar cadastro/aprovação ou prometer. 202/202 testes.
- [ ] Dono: marcar como "Contato pessoal (sem IA)" (Conversas → conversa → botão ou menu ⋯) as pessoas da família/amigos que já
      aparecem no CRM; depois testar com um número conhecido e um desconhecido (roteiro abaixo).
- [x] 13/11 2.1.0-rc.3 (teste real do dono com o número da mãe): novo atendimento sozinho após 12 h parada ou novo clique no
      site; encerramento automático; saudação de retorno + menu; abertura profissional de cada opção; "Recebemos…" só para mídia
      e uma vez por atendimento; falso positivo do filtro (opção 3 transferida à toa) corrigido. 207/207 testes.
- [ ] Dono: repetir o teste pelo site (sem precisar concluir no CRM) e escolher cada opção do menu; conferir os textos em
      Configurações → Modelos de Comunicação da IA (saudação de retorno e as 5 aberturas são editáveis).
- [x] 13/11 Avisos dentro do CRM: ao abrir ou voltar para o CRM, nada do que já foi notificado no celular aparece de novo na tela
      (antes acumulava e repetia em dobro); com o CRM aberto, no máximo 2 avisos por vez, um por conversa. Cache `fm-crm-v31`.
- [x] 13/11 2.1.0-rc.4 (teste real das 12h20): a análise da IA via o histórico de atendimentos antigos e mandava o novo
      atendimento para a equipe; agora vê só o atendimento atual. Botões do site com resposta fixa (menu / cadastro / comércio).
      Lista de conversas abre em "Todas" (conversa concluída não "some"). Teste que reproduz a conversa real (falha na rc.3).
- [ ] Dono: repetir pelo número da mãe: concluir no CRM e clicar "Vim pelo site" (saudação de retorno + menu, sem equipe);
      depois o botão "Tenho um comércio" (saudação + pedido dos dados do comércio).

## 1. Depende do dono (testes e ações que só ele pode fazer)

- [ ] **Testar o app 2.0.107 no celular** (ícone novo + correção do erro "ManageDataLauncherActivity"): instalar por
      cima do 2.0.105/2.0.106 e confirmar que abre e que o ícone aparece certo.
- [ ] **Testar as notificações com o CRM fechado**: Dashboard → "Ativar agora" → Permitir; deixar o app sem
      restrição de bateria no POCO; fechar, bloquear a tela e receber mensagem. Conferir os 3 tipos (mensagem nova,
      IA respondeu, transferência) e se o toque abre a conversa certa. Avisar o Claude para conferir o log do servidor.
- [ ] **Conta no Resend** com fortalezamovegtba@gmail.com e enviar a chave (re_…) — liga o "Esqueci minha senha" por
      e-mail. Até lá, a recuperação é por código de recuperação ou pelo painel do servidor.
- [ ] **Informações oficiais por assunto** (Configurações → Modelos de Comunicação da IA): cadastro, passageiro,
      encomendas, Clube de Vantagens, outros; depois, o site oficial.
- [ ] Trocar a senha inicial do administrador e gerar os códigos de recuperação.
- [ ] Conferir em Configurações se a chave do Gemini está salva e o "Testar conexão" passa.
- [ ] Verificação em duas etapas no Supabase e GitHub (quando tiver o próprio celular).
- [x] 12/11 Hospedagem definitiva decidida: VPS. Ficou o VPS da Integrator Host (o plano da Hostinger foi descartado).
- [x] Migração para o VPS da Integrator Host feita (Debian, Docker, pasta `/opt/fortaleza`).
- [ ] Gestão de frota: auditoria no chat próprio (inclui apagar o projeto Supabase vazio myfktvjbdczfxgppnbua).

## 2. Ordem de desenvolvimento de 11/11 (executar uma etapa por vez, com relatório)

- [x] Etapa 1 — notificações no Android: diagnóstico e correção no código (11/11). Falta o teste no aparelho (seção 1).
- [ ] Etapa 2 — arquivo administrativo digital: fichários de Motoristas, Entregadores/motoqueiros, Parceiros do Clube
      e Comércios; sem duplicar a pessoa que tem mais de uma função; dados e documentos guardados com segurança após
      deploys. **Análise feita em 11/11 (plano em módulos M0–M6 no arquivo-mestre). Aguardando: teste das
      notificações + autorização do dono + 5 decisões:** (1) diferença entre "Parceiro do Clube" e "Comércio parceiro";
      (2) guardar a foto/PDF original dos documentos (necessário para o PDF da Etapa 3); (3) onde guardar os arquivos até
      o VPS (proposta: Supabase Storage, cifrado); (4) gestor pode ver documentos?; (5) guardar CPF/CNPJ?
      Preparação autorizada em 11/11 (só no ramo `etapa2`, sem produção):
      - [x] M0 migrações versionadas + simulação em cópia + relatório de duplicados (11/11, testado com dados fictícios).
      - [x] M1 (parte do banco) pessoas, empresas, vínculos e CPF/CNPJ protegidos (11/11, testado com dados fictícios).
      - [x] M1 (telas) ficha central da pessoa, "adicionar função", aviso de telefone repetido e junção de duplicados
            (só admin) — 11/11, no ambiente de desenvolvimento com dados fictícios (testes automáticos + navegador).
      - [x] M2 entregadores e motociclistas (12/11, ramo etapa2, dados fictícios): módulo próprio com a mesma pessoa podendo ser
            motorista e entregador, situação independente, "Contratado" em verde, documentos, modalidade, dashboard, relatórios,
            WhatsApp. Limitação: a IA ainda não marca os documentos do entregador (só do motorista); marcar manualmente na ficha.
      - [x] Relatórios em PDF em todos os setores, com CSV complementar (12/11, ramo etapa2): ver README "Relatórios em PDF".
            Ainda sem PDF: Conversas, Pessoas, Empresas e ficha individual (Etapa 3); Dashboard (o "Relatório geral" cobre o período).
      - [x] M3 comércios parceiros que pedem entregas (12/11, ramo etapa2, dados fictícios): função independente do Parceiro do
            Clube, empresa central reaproveitada (sem duplicar), situações, histórico, "Ativo na plataforma" em verde, dashboard,
            relatórios (PDF só admin + CSV), WhatsApp, tarefas. Limitações: sem CNPJ/documentos (M4); telefone e WhatsApp são um
            campo só; a IA não cria comércio nem marca documentos; gestor não exporta PDF/CSV de comércios (confirmar com o dono).
      - [x] M4 documentos e armazenamento seguro (12/11, ramo etapa2, dados fictícios): arquivo digital por função, cifrado, versões,
            situações independentes, permissões admin/gestor, CPF/CNPJ cifrados, backup/restauração/verificação, relatório PDF/CSV.
            Limitações: adaptador Supabase só testado com servidor falso; sem antivírus; sem rotação da `FM_DOCS_KEY`; CPF/CNPJ
            "obrigatório" não existe (só desligado/opcional).
      - [ ] DECISÕES DO DONO (M4): (1) manter originais em todas as substituições; (2) armazenamento definitivo (pasta persistente
            do VPS ou Supabase Storage privado) e configuração; (3) quais documentos o gestor pode ver/baixar/conferir;
            (4) quais dados de CPF/CNPJ exigir e guardar em cada cadastro; (5) prazo de retenção de documentos e cadastros encerrados.
            Antes de qualquer uso real: gerar `FM_DOCS_KEY` e `FM_DADOS_KEY` (64 hex) e guardá-las fora do servidor e do repositório.
      - [ ] Próximo (aguardando avaliação do M4 e autorização do dono): etapa seguinte. Depois: IA/WhatsApp ligados à pessoa (hoje o
            cadastro criado pela IA ainda não ganha pessoa).
      - [x] Ficha central da EMPRESA (parceiro do Clube; comércio entra no M3) e preservação dos históricos antigos
            (ficha central mostra os históricos originais de cada ficha; testado que migração e junção não alteram
            nenhum) — 11/11, desenvolvimento, dados fictícios.
      - [ ] Política de retenção e descarte por tipo de dado (decisão da empresa; não usar prazo fixo sem avaliar).
      - [ ] **Migração dos dados reais e deploy da Etapa 2: só depois do teste das notificações + autorização.**
- [ ] Etapa 3 — PDF de cada fichário concluído (o gerador central de PDF já existe desde 12/11) (baixar, imprimir, WhatsApp, e-mail, compartilhar), só por decisão de
      usuário autorizado, com nova versão sem apagar o histórico.
- [ ] Etapa 4 — status reais e independentes para entregadores, parceiros e comércios (verde só para concluído).

### Revisão da exportação PDF/CSV nos Relatórios (12/11/2026, ramo `etapa2`)
- [x] 12/11 PDF + CSV em todos os blocos de Relatórios, Financeiro, listas e Documentos; datas em UTC-3; período em Documentos; resumo com
      Comércios/Documentos; "estimado" nos financeiros; nomes de arquivo com período; botões maiores no celular. 159/159 testes.
- [ ] **Dono:** testar no celular real (APK) baixar, abrir e compartilhar o PDF (a verificação feita foi em Chrome emulando celular).
- [ ] **Dono (decisão):** atendimentos continuam só para o administrador (têm nome e assunto de pessoas); liberar ao gestor só se ele decidir.
- Fora do escopo, só anotado: o filtro de período do cartão "Documentos" da tela de Relatórios considera TODOS os documentos no total e só
  os enviados no período no subtítulo (comportamento do M4, mantido); sem antivírus nos arquivos (M4); app 1.0.x sem Web Share.

### Auditoria geral (12/11/2026, ramo `etapa2`)
- [x] 12/11 IA do WhatsApp: causa encontrada no log de produção (provedor fora do ar, sem nova tentativa); novas tentativas, transferência
      para a equipe quando não dá, recuperação após reinício, estado real na tela e botão "Tentar de novo". Testes com provedor falso.
- [x] 12/11 Ícone antigo no carregamento (quadrado "FM") trocado pelo logotipo oficial; favicon.ico, selo de notificação, cache v25.
- [x] 12/11 Busca com a lupa sobre o texto; botões pequenos no celular; faixa da conversa cortada no celular.
- [x] 12/11 Proteção contra troca acidental da FM_DOCS_KEY; auditoria automática de todas as rotas (401/403/CSRF).
- [ ] **Dono:** cadastrar as informações oficiais da Central (Configurações > Modelos de Comunicação da IA: geral, cadastro, encomendas,
      clube). Sem elas a IA só apresenta os serviços do menu e passa para a equipe — não inventa.
- [x] 12/11 Decisão do dono: a IA continua só no Gemini, **sem segundo provedor** (sem Groq). Quando o Gemini falha, a conversa passa
      para a equipe (comportamento da auditoria). Futuro: contratar a API paga do Gemini e só trocar a chave em Configurações.
- [ ] **Dono:** testar no celular real: falha da IA vira "IA tentando de novo"/transferência; compartilhar e imprimir um PDF pelo Android;
      conferir o logotipo na abertura do app e do navegador depois da publicação.
- [ ] Gerar um APK novo a partir do etapa2 quando for publicar (o app-twa do etapa2 foi igualado ao main; nenhuma mudança de app nesta auditoria).
- Observação (fora do escopo, sem mudança): o WhatsApp de produção reconecta a cada ~50 min (log "Reconectando…"); funciona, mas vale
  acompanhar. `/auth/status` e `/api/health` continuam públicos (backlog).

### Requisição final de 12/11/2026 (ramo `etapa2`, NÃO está em produção)
- [x] 12/11 Fluxo de candidatos a motorista (9 etapas, decisão só do administrador com confirmação, nada automático).
- [x] 12/11 Perfil "Avaliador de cadastros" (lista fechada de rotas, sem acesso administrativo), parecer com histórico imutável.
- [x] 12/11 ~~Integração assinada app do motorista → CRM~~ RETIRADA no mesmo dia (decisão do dono: os dois cadastros são independentes).
      Documentos: todas as versões guardadas (decisão do dono).
- [x] 12/11 Informações oficiais da IA organizadas em 8 assuntos com situação "preenchido/falta" (nada inventado).
- [x] 12/11 Preparação da migração para o VPS (o plano da Hostinger foi descartado; scripts + guia + `SNAPSHOT_MODO=copia`), sem executar nada. 175/175 testes.
- [ ] **Dono:** criar o usuário do avaliador (Configurações → Usuários → perfil "Avaliador de cadastros") quando for usar.
- [ ] **Dono:** escrever as informações oficiais dos 8 assuntos da IA (hoje vazias: a IA não inventa).
- [ ] **Configuração futura (na migração):** `FM_DOCS_KEY`, `FM_DADOS_KEY` geradas na VPS e guardadas no cofre
      de senhas; armazenamento dos documentos no disco da VPS; desligar o cron `crm-manter-acordado`; APK com o domínio novo.
- [ ] **Validação física:** testar o fluxo do avaliador e dos candidatos no celular real (verificado só em Chrome emulando celular).

### Correções do atendimento por IA e 7 documentos (12/11/2026 noite, ramo `etapa2`, NÃO está em produção)
- [x] 12/11 Confirmação rápida de recebimento enquanto a IA processa (uma por fala; não conta como resposta); espera de 15 s → 7 s.
- [x] 12/11 Áudio: novas tentativas na leitura, a IA espera a leitura, aviso honesto quando não dá para ouvir (2 seguidos → equipe).
- [x] 12/11 Conversa concluída + mensagem nova = novo atendimento (limites e "repetida" por atendimento; histórico mantido).
- [x] 12/11 IA ⇄ equipe repetível: assumir para a IA na hora (até no meio da redação); devolver responde a pendente; trocas auditadas.
- [x] 12/11 Origem "site" (e outras) registrada e separada da intenção: menu geral, sem documentos de motorista sem pedido.
- [x] 12/11 Candidato a motorista: 7 documentos obrigatórios independentes (com antecedentes e 3 fotos do veículo); completo só com os 7.
- [x] 12/11 Sem integração com o aplicativo do motorista (retirada); avaliação no CRM não aprova, não cria nem ativa nada na Central.
- [x] 12/11 192/192 testes (17 novos em `test/ia-atendimento.test.js`; provedor e canal FALSOS).
- [ ] **Validação real (dono, depois da publicação autorizada):** áudio de verdade no WhatsApp; tempo até a confirmação e até a resposta;
      concluir e escrever de novo 1 min depois; assumir pelo celular, devolver pelo botão e repetir; clicar no botão do site; mandar os 7
      itens pela conversa. Nada disso foi testado com WhatsApp e Gemini reais.
- [ ] **Dono (opcional):** revisar os textos dos 2 modelos novos (confirmação rápida e áudio não ouvido) em Modelos de Comunicação da IA.
- Observação: a cota grátis do Gemini continua sendo o maior risco de demora/falha (log de 12/11: vários "IA indisponível").

### Etapa final: arquivos do WhatsApp e versão candidata (13/11/2026, ramo `etapa2`, NÃO está em produção)
- [x] 13/11 Fotos/PDFs do WhatsApp guardados cifrados na ficha (ou na espera / pendentes de classificação); texto não conta mais.
- [x] 13/11 Botões do site: os 4 textos reconhecidos como origem "Site"; "Vim pelo site" → menu geral (testado com o texto real do site).
- [x] 13/11 Versão candidata 2.1.0-rc.1, `/api/admin/saude`, procedimento de publicação/rollback e roteiro de testes reais. 199/199 testes.
- [x] **Dono — destino decidido:** VPS da Integrator Host (Render e Hostinger descartados).
- [ ] **Dono — gerar e guardar** `FM_DOCS_KEY` e `FM_DADOS_KEY` (cofre de senhas).
- [ ] **Dono — testes reais** (`docs/ROTEIRO-TESTES-REAIS.md`): WhatsApp, Gemini, áudio, troca IA/equipe, site, 7 documentos, PWA,
      PDF e notificação no celular. Nada disso foi testado com WhatsApp/Gemini reais nem em aparelho físico.
- [ ] Decisão pendente (LGPD): prazo de guarda dos arquivos do WhatsApp que nunca viraram documento (hoje: nada é apagado sozinho).

## 3. Riscos e avisos em aberto

- [ ] Notificações no PWA (pelo Chrome): os 3 tipos se diferenciam por vibração/silêncio, não por som próprio; som
      diferente por tipo com o app fechado só no app Android.
- [ ] WhatsApp por "Dispositivos conectados" (não oficial): risco de bloqueio do número; migração futura para a via
      oficial da Meta.
- [ ] Gemini grátis: o Google pode usar as conversas para melhorar os produtos (aviso na tela).

- [ ] **Arquivos dos documentos não são guardados hoje**: do WhatsApp o CRM guarda só o texto lido (com números
      mascarados); a foto/PDF original é descartada, e o link do WhatsApp expira. Resolver na Etapa 2 (módulo M5).
- [ ] **Crescimento do cofre**: cada retrato leva o banco inteiro (hoje 673 KB) e o histórico guarda até ~63 versões
      (hoje 34 versões = 17 MB; banco do Supabase 31 MB de 500 MB grátis). Documentos NUNCA podem entrar no retrato;
      acompanhar o tamanho no VPS.

## 4. Itens técnicos ainda não validados em uso real

- [ ] Transcrição de áudio e leitura de documentos com mensagens reais do WhatsApp (primeiros casos reais são o teste).
- [ ] Contatos do WhatsApp com identificador LID sem telefone (vínculo manual).
- [ ] Restauração de uma versão antiga do cofre (histórico existe; restauração nunca foi ensaiada).

## 4a. Entregue em 19/11/2026 (VPS Integrator Host; commits cd83f1e e d3c9ae0)

- [x] 19/11 Tirados os dois avisos amarelos das Configurações (WhatsApp "não oficial" e envio ao provedor de IA): uso interno,
      o dono conhece os riscos. Cache `fm-crm-v37`.
- [x] 19/11 Diagnóstico das respostas "fora do combinado": o número ligado é o WhatsApp PESSOAL do dono; a IA respondia família,
      amigos e o Dr. Jean como Central (ex.: pediu CNH ao Dr. Jean). Modelo escolhido sozinho era o `gemini-3.5-flash-lite`.
- [x] 19/11 Regra automática "respondeu pelo celular = pessoal" foi feita e DESFEITA no mesmo dia: o dono atende clientes da
      Fortaleza Move pelo celular também. Ficou: marcação manual (botão da conversa) + ajuste único `marcarPessoaisDeAntes`
      (os 15 contatos com quem ele já conversava pelo celular antes de 19/11 viraram pessoais, como escolha manual; cada um se
      desfaz pelo botão). Coluna `wa_contatos.pessoal_manual`. Cache `fm-crm-v39`.
- [ ] Dono: conferir a lista de contatos pessoais e desfazer os que forem da Fortaleza Move (ex.: "Motorista APP").
- [x] 19/11 Mensagem de voz pelo CRM: microfone na conversa (até 2 min); o servidor converte para OGG/Opus com o ffmpeg
      (instalado na imagem) e envia como áudio de WhatsApp; depois a IA transcreve e o texto fica na mensagem
      (`[mensagem de voz] 🎤 …`) para o contexto. Arquivo em `wa_audio_envio`. Contato pessoal: não transcreve.
- [x] 19/11 Segurar o dedo numa conversa da lista (ou botão direito) abre as opções: abrir, marcar como lida, resolver/reabrir,
      contato pessoal e excluir (as duas últimas só administrador).
- [x] 19/11 Barra de baixo do celular sem "Configurações" (fica no menu lateral e na foto do topo). Faixa de abas das
      Configurações abre na aba escolhida. Cache `fm-crm-v42`.
- [ ] Dono: testar a mensagem de voz com o WhatsApp conectado (o navegador vai pedir permissão do microfone).
- [x] 19/11 tarde: telas mais rápidas. No VPS, nginx do CRM com HTTP/2 e gzip para JSON/JS/CSS (`/etc/nginx/snippets/crm-proxy.conf`
      e `sites-enabled/crm`; backups em `/var/backups/fortaleza-painel/nginx-*`): JS de 47 KB caiu para 13 KB. Conversa aberta:
      a cada 4 s só pergunta se há mensagem nova (`?depois=`), redesenha tudo a cada 12 s, lista a cada 8 s; fotos da equipe não
      seguram a abertura da tela. Transcrição de áudio agora aparece sozinha (a tela não percebia texto mudado). Cache `fm-crm-v43`.
- [ ] Decisão do dono: transcrever também os áudios que ele manda para contatos marcados como pessoais (hoje não transcreve).
- [x] 19/11 Etapa 1 (3cf4496): menu e segundos menus "premium" (emojis e negrito; continua em texto porque botões/listas de
      toque não funcionam bem pelo "Dispositivos conectados"); modelo `atendente_iniciou` enviado ao apertar Assumir no CRM
      (não vai pelo celular); foto de perfil dos usuários (`src/fotos.js`, tabela `user_fotos`), no menu, topo, Configurações,
      usuários e conversas. Cache `fm-crm-v40`.
- [x] 19/11 Etapa 2: Configurações com menu lateral por seções (Minha conta, Segurança, Notificações, Organização, Usuários,
      WhatsApp, IA, Central de atendimento, Auditoria, Sobre); no celular vira faixa de abas. Cache `fm-crm-v41`.
- [ ] Dono: conferir no celular as Configurações novas, colocar a foto de perfil e testar o "Assumir" numa conversa.
- [ ] Ideia: botões/listas de toque de verdade só com a API oficial do WhatsApp (Meta). Estudar custo e migração no futuro.
- [x] 19/11 Pausa depois da resposta da equipe: 2 min → 12 h (ajuste único `ajuste_20261119_pausa`).
- [x] 19/11 Gemini: prefere o Flash mais novo; Flash-Lite só se não houver Flash da mesma geração. Cache `fm-crm-v38`.
- [ ] Dono: religar o WhatsApp em Configurações e acompanhar as primeiras respostas (o Flash tem cota grátis diária menor;
      se estourar, a conversa vai para a equipe com o motivo "falha_ia").
- [x] 19/11 Tipo de contato (Comercial / cliente ou Pessoal): escolha clara no ⋯, no segurar o dedo e no topo da conversa;
      etiqueta laranja "Pessoal" na lista e filtro "Contatos pessoais". Pessoal = a IA não lê nem responde. Cache `fm-crm-v44`.
- [x] 19/11 Botão direto "Pessoal" / "Comercial" na faixa do atendimento (ao lado de Devolver/Concluir). Cache `fm-crm-v45`.
- [x] 19/11 Foto de perfil não some mais ao abrir/atualizar o app: `/meta` e `/auth/status` passam a trazer a versão da foto.
- [x] 19/11 Menu do chat: a IA manda o menu quando pedem em frase ("me manda o menu", "quais as opções de atendimento", "tem um menu?"), não só com a palavra exata. Cache `fm-crm-v46`.
- [x] 19/11 Respostas aprendidas: quando a IA transfere por falta de informação, guarda a pergunta; em Configurações > Central de atendimento, o dono vê a dupla (pergunta + sugestão de resposta da equipe), ajusta e aprova. Aprovadas entram no prompt (`respostas_prontas`) e a IA responde sozinha perguntas parecidas. Tabela `ia_aprendizado`. Cache `fm-crm-v47`.
- [x] 19/11 Tela de conversas no celular preenche até o rodapé (sem espaço em branco) e contador vermelho de conversas aguardando atendimento no ícone Conversas do menu. Cache `fm-crm-v48`.
- [ ] 20 testes já falhavam antes de 19/11 no ambiente de teste do VPS (arquivo digital, e-mail, `urlBaseValida`): conferir
      se são só de ambiente.

## 4b. Entregue em 13/11/2026 (rc.7)

- [x] 13/11 Menu do WhatsApp por público (passageiros e clientes / comércios / motoristas / outros) com segundos menus de encomendas e comércios.
- [x] 13/11 Painel inicial com os atendimentos do WhatsApp (dependem de você, com a IA, aguardando o cliente, concluídos, por assunto).
- [x] 13/11 (rc.8) Todos os cartões do dashboard são clicáveis e abrem a lista já filtrada (faixa "Filtro do painel" com "Ver todos").
- [x] 13/11 (rc.9) Ficha do motorista/entregador com 1ª habilitação e validade da CNH, preenchidas pelo documento lido.
- [ ] Decidir com o dono: guardar o NÚMERO DE REGISTRO da CNH? (proposta: campo cifrado, só admin; hoje fica só no arquivo da CNH no arquivo digital).
- [ ] Dono: conferir `armazenamento_pronto` e `prova: ok` em `/api/admin/saude` (a `DOCS_SUPABASE_KEY` já está no `crm.env` do VPS).
- [ ] Testar no WhatsApp real o menu novo (2 e 3 e seus segundos menus, 0) e conferir o painel com conversas de verdade.

## 5. Backlog (melhorias conhecidas, sem prazo)

- [ ] WhatsApp: enviar foto/áudio/documento pelo CRM; histórico opcional de contatos.
- [ ] Kanban no celular: arrastar não funciona no toque; falta menu no cartão para mudar a situação.
- [ ] CSP ainda permite estilos inline (`style-src 'unsafe-inline'`).
- [ ] Sem lixeira (exclusão lógica), sem migrações de esquema, sem limpeza da trilha de auditoria.
- [ ] Limite de tentativas em memória (zera ao reiniciar).
- [ ] Edição sem controle de conflito (duas pessoas editando o mesmo cadastro).
- [ ] Detalhe da tarefa mostra o vínculo como `#id`; formulários não enviam com Enter; fechar o formulário não avisa
      sobre alterações não salvas.
- [ ] `/auth/status` e `/api/health` públicos (nome da organização e se precisa de configuração inicial).
- [ ] Leitura local de documentos (sem enviar ao Google) — ideia para o futuro.
