# Plano de autenticação individual e auditoria — OmegaCMMS

**Branch de trabalho:** `auth-individual-dev`  
**Branch principal preservada:** `main`  
**Status:** levantamento concluído; implementação ainda não aplicada.

## 1. O que foi encontrado no código atual

O sistema é uma aplicação web de página única (`index.html`) com Supabase JS, cache local e fila de sincronização offline.

Pontos que precisam ser corrigidos antes de uso real:

1. **Login compartilhado:** a tela usa um e-mail fixo e uma senha compartilhada definidos no JavaScript público.
2. **Perfil não é identidade:** o mecânico é escolhido em uma lista local. Isso não prova qual conta autenticada realizou uma operação.
3. **Porta de acesso apenas no navegador:** existe uma senha de mecânico validada no próprio JavaScript. Ela não protege o banco.
4. **Modo offline sem autor confiável:** a fila local guarda alterações sem associá-las de forma imutável ao UUID da conta que as criou.
5. **RLS permissiva:** as seis tabelas operacionais têm a política `logados` (`ALL`) para qualquer usuário autenticado, com leitura e gravação liberadas.
6. **Auditoria incompleta:** a tabela `omega_auditoria` existe, mas o levantamento anterior não encontrou função ou trigger que registre automaticamente as alterações.
7. **Dados de demonstração:** a rotina de inicialização pode criar dados fictícios localmente e colocá-los na fila de envio. Isso precisa ser separado dos dados reais, sem apagar registros existentes.

## 2. Decisões funcionais já definidas

- Cada funcionário terá usuário e senha individuais; não será exigido e-mail pessoal.
- Todos os funcionários terão os mesmos privilégios operacionais.
- Marcos terá uma permissão adicional para criar usuários, desativar contas e redefinir senhas.
- A gestão de contas será feita dentro do OmegaCMMS, sem acesso de Marcos ao painel do Supabase.
- O sistema registrará o autor autenticado de cada inclusão, alteração e exclusão, independentemente do mecânico responsável pelo serviço.
- Registros e histórico existentes devem ser preservados.

## 3. Estrutura de autenticação prevista

O Supabase Auth continua responsável por validar as senhas. Para permitir login sem e-mail pessoal, o frontend converterá o nome de usuário em um identificador interno de e-mail sintético, por exemplo `marcos@usuarios.omega.invalid`. Esse endereço não será usado para enviar mensagens.

A tabela `omega_acessos` será a ligação entre a conta Auth e o perfil operacional:

- `user_id`: UUID da conta Auth;
- `mecanico_id`: perfil correspondente em `mecanicos`;
- `usuario`: nome de usuário para login;
- `pode_gerenciar_usuarios`: autorização administrativa;
- `ativo`: permite bloquear o acesso sem apagar o histórico;
- `criado_em`: data de criação.

A conta de Marcos já foi criada e vinculada ao perfil Marcos. O vínculo confirmado anteriormente usa `pode_gerenciar_usuarios = true` e `ativo = true`.

**Regra importante:** o frontend nunca poderá conceder a si mesmo a permissão administrativa. A autorização será conferida no servidor, usando a linha de `omega_acessos` vinculada ao UUID autenticado.

## 4. Gestão de usuários sem abrir o Supabase

Será criada uma área visível somente para contas ativas com permissão administrativa. Nela, Marcos poderá:

- cadastrar funcionário com nome, usuário e senha inicial;
- vincular o acesso a um perfil de mecânico existente ou criar o perfil;
- desativar e reativar uma conta;
- redefinir a senha de um funcionário.

Essas operações serão executadas por uma Supabase Edge Function protegida. A função deverá validar o token da sessão, confirmar que o solicitante está ativo e tem `pode_gerenciar_usuarios = true`, e só então usar a chave administrativa do Supabase no servidor. A chave `service_role` ficará apenas nos secrets da função — nunca no HTML, JavaScript ou navegador.

## 5. Auditoria

Será implementado um trigger no banco para registrar automaticamente operações nas tabelas operacionais:

- `anexos`;
- `categorias`;
- `mecanicos`;
- `ordens_servico`;
- `revisoes`;
- `veiculos`.

Cada evento deverá guardar tabela, ID do registro, operação, UUID do autor, nome de usuário, nome associado ao perfil e dados anteriores/novos quando aplicável.

A tabela `omega_auditoria` não ficará legível por todos os funcionários. A leitura será reservada a quem tiver autorização administrativa. A gravação será feita pelo trigger, não diretamente pelo navegador.

## 6. Segurança do banco

As políticas abertas `logados` serão substituídas por políticas que exijam uma conta autenticada e ativa em `omega_acessos`. Todos os funcionários ativos manterão os mesmos privilégios operacionais, conforme a regra combinada.

A tabela `omega_acessos` permitirá ao usuário consultar somente o próprio vínculo. O navegador não poderá criar ou alterar vínculos, nem promover contas a administradoras.

Antes de escrever a migração SQL definitiva, é necessário confirmar os tipos, defaults, chaves estrangeiras e políticas atuais de todas as tabelas. Isso evita presumir detalhes do banco ou afetar registros existentes.

## 7. Modo offline

O modo offline será preservado, mas com uma regra de autoria:

- cada operação colocada na fila guardará o UUID autenticado que a criou;
- a sincronização só poderá enviar a fila quando a sessão atual pertencer ao mesmo UUID;
- se outra pessoa entrar no aparelho, a fila do usuário anterior ficará bloqueada, sem ser atribuída à nova pessoa;
- operações criadas sem uma sessão válida não serão sincronizadas como se fossem de um funcionário;
- a interface informará quando houver alterações pendentes de outro usuário.

A fila e o cache existentes não serão apagados durante a migração.

## 8. Sequência de implementação

1. Confirmar o esquema SQL real e as políticas atuais.
2. Criar migração SQL revisável para funções auxiliares, políticas RLS e triggers de auditoria.
3. Criar a Edge Function de gestão de contas.
4. Substituir o login compartilhado por usuário e senha individuais.
5. Vincular a sessão ao perfil de mecânico e retirar a senha administrativa local.
6. Proteger a fila offline contra troca de usuário.
7. Criar a tela de gestão de usuários para Marcos.
8. Testar login, conta desativada, permissões, auditoria, troca de usuário e sincronização offline.
9. Só depois avaliar a publicação para uso real.

## 9. Pendência necessária antes da migração SQL

Precisamos confirmar, diretamente no Supabase, a definição completa das colunas das seis tabelas operacionais e das duas tabelas de acesso/auditoria, incluindo defaults e constraints. Também precisamos confirmar se `omega_auditoria.id` é identity/serial e se `omega_acessos.mecanico_id` já possui chave estrangeira.

**Nenhuma tabela, política, usuário ou registro existente foi apagado ou alterado por este documento.** Este arquivo é apenas o plano de implementação na branch de desenvolvimento.
