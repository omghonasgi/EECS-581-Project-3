-- TripTrace - Sprint 3, Arin Shah
-- Req 15 backend (friend requests / friendships) + Req 18 comments table.
--
-- Run once in the Supabase dashboard: SQL Editor -> New query -> paste -> Run.
-- Safe to re-run. Needs 001 (profiles, touch_updated_at) and 002 (experiences).
--
-- Frontend usage (all through the shared client in src/lib/supabase.ts):
--
--   Adam (friend request UI):
--     supabase.rpc('send_friend_request',    { p_username: 'jal' })
--     supabase.rpc('accept_friend_request',  { p_request_id: 12 })
--     supabase.rpc('decline_friend_request', { p_request_id: 12 })
--     supabase.rpc('remove_friendship',      { p_friendship_id: 12 })  -- unfriend / cancel a sent request
--     supabase.rpc('my_friendships')   -> [{ id, friend_id, friend_username, status, direction, created_at }]
--          status:    'pending' | 'accepted'
--          direction: 'incoming' (they asked you) | 'outgoing' (you asked them)
--
--   Jal (comment UI):
--     supabase.rpc('list_comments', { p_experience_id: 5 })
--          -> [{ id, experience_id, author_id, author_username, body, created_at, updated_at }]
--     supabase.from('comments').insert({ experience_id: 5, body: 'Looks fun!' })
--     supabase.from('comments').update({ body }).eq('id', commentId)   -- author only
--     supabase.from('comments').delete().eq('id', commentId)           -- author or experience owner
--
-- Errors raised by the helpers have readable messages; show error.message.

-- ===========================================================================
-- friendships
-- One row per pair of users. A request starts as 'pending' and becomes
-- 'accepted'. Declining or unfriending deletes the row, so the pair can try
-- again later. Only one row may ever exist per pair, in either direction.
-- ===========================================================================
create table if not exists public.friendships (
  id           bigint generated always as identity primary key,
  requester_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  addressee_id uuid not null references auth.users (id) on delete cascade,
  status       text not null default 'pending' check (status in ('pending', 'accepted')),
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  check (requester_id <> addressee_id)
);

-- Unique pair regardless of who asked: (A,B) and (B,A) count as the same pair.
create unique index if not exists friendships_pair_key
  on public.friendships (least(requester_id, addressee_id), greatest(requester_id, addressee_id));
create index if not exists friendships_addressee_idx on public.friendships (addressee_id);

drop trigger if exists friendships_touch_updated_at on public.friendships;
create trigger friendships_touch_updated_at
  before update on public.friendships
  for each row execute function public.touch_updated_at();   -- defined in 001

-- RLS: you only see rows you are part of. There are no insert/update
-- policies on purpose: every change goes through the helpers below, which
-- enforce the rules (no self requests, no duplicates, only the addressee
-- can accept). Either side may delete (cancel / decline / unfriend).
alter table public.friendships enable row level security;

drop policy if exists "friendships: select own" on public.friendships;
create policy "friendships: select own" on public.friendships
  for select to authenticated
  using (auth.uid() in (requester_id, addressee_id));

drop policy if exists "friendships: delete own" on public.friendships;
create policy "friendships: delete own" on public.friendships
  for delete to authenticated
  using (auth.uid() in (requester_id, addressee_id));

-- ---------------------------------------------------------------------------
-- are_friends(a, b): true only for an accepted friendship. Used by the
-- comments policies. SECURITY DEFINER so it can check rows the caller can't see.
-- ---------------------------------------------------------------------------
create or replace function public.are_friends(p_user_a uuid, p_user_b uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.friendships f
    where f.status = 'accepted'
      and least(f.requester_id, f.addressee_id)    = least(p_user_a, p_user_b)
      and greatest(f.requester_id, f.addressee_id) = greatest(p_user_a, p_user_b)
  );
$$;

-- ---------------------------------------------------------------------------
-- send_friend_request(username)
-- If that user already sent YOU a pending request, this accepts it instead
-- of creating a duplicate.
-- ---------------------------------------------------------------------------
create or replace function public.send_friend_request(p_username text)
returns public.friendships
language plpgsql
security definer
set search_path = public
as $$
declare
  me       uuid := auth.uid();
  them     uuid;
  existing public.friendships;
  result   public.friendships;
begin
  if me is null then
    raise exception 'You must be signed in.';
  end if;

  select id into them from public.profiles
  where lower(username) = lower(trim(p_username));

  if them is null then
    raise exception 'No user with that username.';
  end if;
  if them = me then
    raise exception 'You can''t send a friend request to yourself.';
  end if;

  select * into existing from public.friendships f
  where least(f.requester_id, f.addressee_id)    = least(me, them)
    and greatest(f.requester_id, f.addressee_id) = greatest(me, them);

  if found then
    if existing.status = 'accepted' then
      raise exception 'You are already friends.';
    elsif existing.requester_id = me then
      raise exception 'Friend request already sent.';
    else
      -- They already asked you: accept it.
      update public.friendships set status = 'accepted'
      where id = existing.id
      returning * into result;
      return result;
    end if;
  end if;

  insert into public.friendships (requester_id, addressee_id, status)
  values (me, them, 'pending')
  returning * into result;
  return result;
exception
  when unique_violation then
    -- Both users clicked at the same moment.
    raise exception 'Friend request already sent.';
end;
$$;

-- accept_friend_request(id): only the person who received it can accept.
create or replace function public.accept_friend_request(p_request_id bigint)
returns public.friendships
language plpgsql
security definer
set search_path = public
as $$
declare
  result public.friendships;
begin
  update public.friendships
     set status = 'accepted'
   where id = p_request_id
     and addressee_id = auth.uid()
     and status = 'pending'
  returning * into result;

  if not found then
    raise exception 'Friend request not found.';
  end if;
  return result;
end;
$$;

-- decline_friend_request(id): only the receiver; deletes the pending row.
create or replace function public.decline_friend_request(p_request_id bigint)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  delete from public.friendships
   where id = p_request_id
     and addressee_id = auth.uid()
     and status = 'pending';

  if not found then
    raise exception 'Friend request not found.';
  end if;
end;
$$;

-- remove_friendship(id): either side; cancels a sent request or unfriends.
create or replace function public.remove_friendship(p_friendship_id bigint)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  delete from public.friendships
   where id = p_friendship_id
     and auth.uid() in (requester_id, addressee_id);

  if not found then
    raise exception 'Friendship not found.';
  end if;
end;
$$;

-- my_friendships(): everything Adam's UI needs in one call, with the other
-- person's username (profiles RLS only lets you read your own row, so this
-- returns just the username, never their email).
create or replace function public.my_friendships()
returns table (
  id              bigint,
  friend_id       uuid,
  friend_username text,
  status          text,
  direction       text,
  created_at      timestamptz
)
language sql
stable
security definer
set search_path = public
as $$
  select f.id,
         p.id,
         p.username,
         f.status,
         case when f.requester_id = auth.uid() then 'outgoing' else 'incoming' end,
         f.created_at
  from public.friendships f
  join public.profiles p
    on p.id = case when f.requester_id = auth.uid() then f.addressee_id else f.requester_id end
  where auth.uid() in (f.requester_id, f.addressee_id)
  order by f.created_at desc;
$$;

-- ===========================================================================
-- comments
-- ===========================================================================
create table if not exists public.comments (
  id            bigint generated always as identity primary key,
  experience_id bigint not null references public.experiences (id) on delete cascade,
  author_id     uuid not null default auth.uid() references auth.users (id) on delete cascade,
  body          text not null check (char_length(trim(body)) between 1 and 2000),
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now()
);

create index if not exists comments_experience_id_idx on public.comments (experience_id, created_at);

drop trigger if exists comments_touch_updated_at on public.comments;
create trigger comments_touch_updated_at
  before update on public.comments
  for each row execute function public.touch_updated_at();

-- Who owns an experience. SECURITY DEFINER because experiences RLS hides
-- other users' rows, and the comment policies need to know the owner.
create or replace function public.experience_owner(p_experience_id bigint)
returns uuid
language sql
stable
security definer
set search_path = public
as $$
  select user_id from public.experiences where id = p_experience_id;
$$;

-- Can the signed-in user see/comment on this experience?
-- The owner, or an accepted friend of the owner.
create or replace function public.can_comment_on(p_experience_id bigint)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(
    (select e.user_id = auth.uid() or public.are_friends(e.user_id, auth.uid())
       from public.experiences e where e.id = p_experience_id),
    false
  );
$$;

alter table public.comments enable row level security;

-- Read: accepted friends of the experience owner (and the owner, so they can
-- read comments on their own trip). Unfriending hides them again.
drop policy if exists "comments: select friends" on public.comments;
create policy "comments: select friends" on public.comments
  for select to authenticated
  using (public.can_comment_on(experience_id));

-- Write: same people, and only as themselves.
drop policy if exists "comments: insert friends" on public.comments;
create policy "comments: insert friends" on public.comments
  for insert to authenticated
  with check (author_id = auth.uid() and public.can_comment_on(experience_id));

-- Edit: only your own comment, and only while you still have access.
drop policy if exists "comments: update own" on public.comments;
create policy "comments: update own" on public.comments
  for update to authenticated
  using (author_id = auth.uid())
  with check (author_id = auth.uid() and public.can_comment_on(experience_id));

-- Delete: the author, or the owner of the experience (moderating their trip).
drop policy if exists "comments: delete own or owner" on public.comments;
create policy "comments: delete own or owner" on public.comments
  for delete to authenticated
  using (author_id = auth.uid() or public.experience_owner(experience_id) = auth.uid());

-- list_comments(experience_id): comments oldest-first with the author's
-- username, for Jal's UI. Returns nothing if you don't have access.
create or replace function public.list_comments(p_experience_id bigint)
returns table (
  id              bigint,
  experience_id   bigint,
  author_id       uuid,
  author_username text,
  body            text,
  created_at      timestamptz,
  updated_at      timestamptz
)
language sql
stable
security definer
set search_path = public
as $$
  select c.id, c.experience_id, c.author_id, p.username, c.body, c.created_at, c.updated_at
  from public.comments c
  join public.profiles p on p.id = c.author_id
  where c.experience_id = p_experience_id
    and public.can_comment_on(p_experience_id)
  order by c.created_at asc;
$$;

-- ---------------------------------------------------------------------------
-- Only signed-in users may call the helpers.
-- ---------------------------------------------------------------------------
revoke all on function public.are_friends(uuid, uuid)             from public, anon;
revoke all on function public.send_friend_request(text)            from public, anon;
revoke all on function public.accept_friend_request(bigint)        from public, anon;
revoke all on function public.decline_friend_request(bigint)       from public, anon;
revoke all on function public.remove_friendship(bigint)            from public, anon;
revoke all on function public.my_friendships()                     from public, anon;
revoke all on function public.experience_owner(bigint)             from public, anon;
revoke all on function public.can_comment_on(bigint)               from public, anon;
revoke all on function public.list_comments(bigint)                from public, anon;

grant execute on function public.are_friends(uuid, uuid)           to authenticated;
grant execute on function public.send_friend_request(text)         to authenticated;
grant execute on function public.accept_friend_request(bigint)     to authenticated;
grant execute on function public.decline_friend_request(bigint)    to authenticated;
grant execute on function public.remove_friendship(bigint)         to authenticated;
grant execute on function public.my_friendships()                  to authenticated;
grant execute on function public.experience_owner(bigint)          to authenticated;
grant execute on function public.can_comment_on(bigint)            to authenticated;
grant execute on function public.list_comments(bigint)             to authenticated;
