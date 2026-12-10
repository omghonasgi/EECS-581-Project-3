-- TripTrace - Sprint 3, Axel Bengoa
-- Req 17 share flag + Req 16 live friends list.
--
-- Run once in the Supabase dashboard: SQL Editor -> New query -> paste -> Run.
-- Safe to re-run. Needs 002 (experiences) and 003 (friendships).

-- ---------------------------------------------------------------------------
-- shared_with_friends: set by the "Share with friends" checkbox on the
-- create/edit experience form. Off by default, so nothing is shared unless
-- the owner opts in.
--
-- NOTE for Marcos / Om: this column only stores the choice. The RLS policy
-- that lets accepted friends read rows where shared_with_friends = true
-- (and the matching storage policy for their photos) is Marcos's slice.
-- Use are_friends(auth.uid(), user_id) from 003 for that check.
-- ---------------------------------------------------------------------------
alter table public.experiences
  add column if not exists shared_with_friends boolean not null default false;

create index if not exists experiences_shared_idx
  on public.experiences (user_id) where shared_with_friends;

-- ---------------------------------------------------------------------------
-- Realtime on friendships, so the Friends page updates for the person who
-- SENT a request as soon as the other side accepts it (no refresh needed).
-- RLS still applies: users only receive changes to rows they can select.
-- ---------------------------------------------------------------------------
do $$
begin
  alter publication supabase_realtime add table public.friendships;
exception
  when duplicate_object then null;  -- already added
end;
$$;
