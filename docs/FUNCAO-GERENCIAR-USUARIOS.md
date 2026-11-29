# Função segura de gerenciamento de usuários

Branch: `auth-individual-dev`

**Status:** código revisado e preparado no GitHub; ainda não implantado no Supabase e ainda não testado no projeto real.

## O que a função faz

Arquivo: `supabase/functions/gerenciar-usuarios/index.ts`

- `list`: lista contas e nomes dos funcionários.
- `create`: cria uma conta Auth com e-mail interno `usuario@usuarios.omega.invalid`, associa um perfil existente com o mesmo nome se ele ainda não tiver conta; se não houver perfil, cria um novo em `mecanicos`; depois cria o vínculo em `omega_acessos`.
- `set_active`: bloqueia/desbloqueia o login no Auth e atualiza `omega_acessos.ativo`.
- `reset_password`: redefine a senha de uma conta.

Novos funcionários recebem sempre `pode_gerenciar_usuarios = false`.

## Proteções implementadas no código

- Aceita somente POST, além do preflight OPTIONS.
- Valida o token com `auth.getUser(token)`.
- Consulta `omega_acessos` no servidor em cada chamada.
- Exige que o solicitante esteja ativo e tenha `pode_gerenciar_usuarios = true`.
- Não confia em metadata ou permissões enviadas pelo navegador.
- Valida nome, usuário, senha, UUID e ação solicitada.
- Trata erros na verificação de nome de usuário já utilizado.
- Reutiliza perfil de mecânico existente com o mesmo nome quando ele ainda não está vinculado a outra conta, evitando duplicação comum.
- Reverte tentativas parciais de criação quando a conta Auth ou o vínculo não podem ser concluídos.
- Impede o administrador de desativar a própria conta enquanto está conectado.
- Não oferece exclusão de conta: o funcionário deve ser desativado para preservar histórico.

A configuração existe em `supabase/config.toml`:

```toml
[functions.gerenciar-usuarios]
verify_jwt = true
```

A função também valida o token dentro do próprio código. A verificação JWT da plataforma deve permanecer habilitada.

## Secret

A função precisa da variável `SUPABASE_SERVICE_ROLE_KEY` configurada como secret no projeto Supabase. Nunca inserir essa chave em `index.html`, GitHub Pages ou qualquer código do navegador. Nunca enviar a chave pelo chat.

As variáveis padrão `SUPABASE_URL` e `SUPABASE_ANON_KEY` também são lidas no ambiente da função.

## Atenção: dependência do schema real

A função tenta inserir um novo perfil usando `id` e `nome` na tabela `mecanicos`. O diagnóstico anterior identificou a estrutura da tabela, mas precisamos confirmar novamente se não existem colunas obrigatórias sem valor padrão antes do teste de criação.

O reaproveitamento de perfil procura correspondência exata do nome. Se houver mais de um perfil com o mesmo nome, a criação é interrompida para evitar associação incorreta. Se o perfil já estiver associado a outra conta, também é interrompida.

## Implantação e testes pendentes

Ainda não implantar até confirmar o projeto Supabase correto e revisar o schema real.

Depois de configurar o secret e implantar a função, testar com Marcos:
1. Abrir a aba Usuários e listar as contas.
2. Criar uma conta de teste associada a um funcionário de teste.
3. Confirmar login com usuário e senha.
4. Redefinir a senha e testar a nova senha.
5. Desativar a conta e confirmar que ela perde acesso.
6. Reativar e confirmar o retorno do acesso.
7. Confirmar que funcionário comum não consegue chamar ações administrativas.
8. Confirmar que a criação não duplica perfis existentes.

## Observações

- O e-mail sintético `.invalid` já foi confirmado para a conta Marcos; criação de novos usuários nesse padrão ainda precisa ser testada.
- A interface administrativa está integrada em `index.html`, mas depende da função implantada.
- Nenhuma alteração foi aplicada diretamente no Supabase por este trabalho.
