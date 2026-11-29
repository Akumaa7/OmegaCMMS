# Função segura de gerenciamento de usuários

Branch: `auth-individual-dev`
Status: código preparado e tela administrativa integrada em `index.html`; função ainda não implantada no Supabase.

## O que a função faz

Arquivo: `supabase/functions/gerenciar-usuarios/index.ts`

- `list`: lista contas e nomes dos funcionários.
- `create`: cria a conta Auth com e-mail interno `usuario@usuarios.omega.invalid`, cria o cadastro em `mecanicos` e vincula em `omega_acessos`.
- `set_active`: ativa ou desativa uma conta no Auth e em `omega_acessos`.
- `reset_password`: redefine a senha de uma conta.

Todas as chamadas exigem uma sessão Supabase válida e consultam `omega_acessos` no banco para confirmar que o solicitante está ativo e tem `pode_gerenciar_usuarios = true`. A função não confia em permissões enviadas pelo navegador.

## Proteção

- A verificação JWT está explicitamente habilitada em `supabase/config.toml`.
- A chave service role é usada apenas como variável secreta no ambiente da Edge Function.
- Nunca colocar `SUPABASE_SERVICE_ROLE_KEY` no `index.html), no GitHub Pages ou em qualquer código executado no navegador.
- A função não concede permissão administrativa aos novos funcionários.
- Não permite que o administrador desative a própria conta enquanto está conectado.

## Implantação futura

Ainda não implantar até concluir a revisão do código e do fluxo de login/offline.

Quando for a hora, a função deverá ser implantada no projeto Supabase correto, com as variáveis de ambiente padrão do Supabase disponíveis. Depois, testar primeiro com a conta Marcos:
1. Listar usuários.
2. Criar uma conta de teste com senha inicial temporária.
3. Confirmar que o funcionário consegue entrar com usuário e senha.
4. Redefinir a senha.
5. Desativar a conta e confirmar que ela não consegue usar o sistema.
6. Reativar e confirmar o acesso.

## Observações

- O e-mail sintético `.invalid` foi confirmado no Auth para a conta Marcos. A criação de novas contas com esse padrão ainda deve ser testada na função implantada.
- A função cria um registro novo em `mecanicos` para cada novo acesso. Não reutiliza nem apaga perfis existentes.
- As chamadas de criação usam operações compensatórias para remover a conta Auth/perfil recém-criados se uma etapa posterior falhar. Isso reduz risco de cadastros parciais, mas não substitui testes.
- A interface administrativa ainda será implementada no aplicativo.
