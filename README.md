# Central de Gestão

Painel de gestão de **Processos, Manutenção e Infra**:

- **Login por e-mail** (Supabase Auth). Sem login, ninguém vê nem altera os dados.
- **Kanban por unidade**: Backlog → A fazer → Em andamento → Em validação → Concluído.
- **Projetos estilo MS Project**: tarefas, duração, início/término calculados, predecessoras, responsável, % concluído e Gantt.
- **Tempo real**: o que um usuário altera aparece na tela dos outros na hora.
- **Logs de auditoria**: quem criou, alterou ou excluiu o quê, onde, quando, com o valor antes → depois. Os logs não podem ser editados nem apagados pelos usuários.

Sem o `config.js` preenchido, o site abre em **modo demonstração** (dados só no navegador).

## Configuração (uma vez)

1. Crie um projeto em [supabase.com](https://supabase.com).
2. No Supabase, abra o **SQL Editor**, cole todo o conteúdo de [`supabase.sql`](supabase.sql) e clique em **Run**.
   - Rode só uma vez. Se rodar de novo, as linhas `alter publication` vão dar erro de "already member" — pode ignorar.
3. Em **Project Settings → API**, copie a **Project URL** e a chave **anon / public**.
4. Cole as duas no arquivo [`config.js`](config.js) deste repositório e faça commit.
5. Em **Authentication → URL Configuration**, coloque o endereço do site do GitHub Pages em **Site URL** (para os links de confirmação e de recuperação de senha voltarem para o site).
6. Controle de quem entra (recomendado): em **Authentication**, desative o cadastro aberto ("Allow new users to sign up") e convide as pessoas pelo e-mail em **Authentication → Users → Invite user**. Se deixar o cadastro aberto, qualquer pessoa com o link consegue criar conta.

> Os nomes dos menus do Supabase podem mudar com o tempo; se algum não bater, procure pelo nome equivalente.

## Publicação (GitHub Pages)

**Settings → Pages → Build and deployment → Source: Deploy from a branch → Branch: `main` / `(root)` → Save.**
O endereço fica `https://<usuario>.github.io/<repositorio>/`.

## Arquivos

| Arquivo | O que é |
|---|---|
| `index.html` | O sistema inteiro (tela de login, painel, Kanban, projetos, logs) |
| `config.js` | Endereço e chave pública do Supabase |
| `supabase.sql` | Tabelas, regras de segurança (RLS), tempo real e unidades iniciais |

A chave **anon** pode ficar pública no repositório: o acesso aos dados é protegido pelas regras de segurança do `supabase.sql`, que só liberam leitura e escrita para usuários logados. **Nunca** coloque a chave `service_role` aqui.
