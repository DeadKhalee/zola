-- Zola communications + support conversations
-- 0013_communications_support.sql
-- Keep identity documents with approved KYC providers. This migration stores only provider references and support text.

alter table public.notifications
  add column if not exists source_event_id uuid references public.outbox_events(id);

create unique index if not exists notifications_source_event_uq
  on public.notifications (source_event_id) where source_event_id is not null;

create table if not exists public.support_messages (
  id           uuid primary key default gen_random_uuid(),
  case_id      uuid not null references public.support_cases(id),
  sender_type  text not null check (sender_type in ('user','staff','system')),
  sender_id    uuid references auth.users(id),
  visibility   text not null default 'public' check (visibility in ('public','internal')),
  body         text not null check (length(btrim(body)) between 1 and 4000),
  created_at   timestamptz not null default now(),
  check ((sender_type = 'system' and sender_id is null) or (sender_type <> 'system' and sender_id is not null))
);

create index if not exists support_messages_case_time_idx
  on public.support_messages (case_id, created_at, id);

alter table public.support_messages enable row level security;
revoke all on public.support_messages from anon, authenticated;
grant select, insert, update, delete on public.support_messages to service_role;

-- Backend-only mutation boundary remains in place for notifications.
grant select, insert, update, delete on public.notifications to service_role;