-- TripTrace - Sprint 3, Marcos Lepage
-- Req 17 backend: accepted friends can read experiences shared with friends,
-- their photo rows, and the photo files in Storage. Read-only: the existing
-- "own rows" policies from 002 still limit insert/update/delete to the owner.
--
-- Run once in the Supabase dashboard: SQL Editor -> New query -> paste -> Run.
-- Safe to re-run. Needs 002 (experiences, photos, bucket), 003 (are_friends)
-- and 004 (shared_with_friends).
--
-- Frontend usage (Om):
--   Own + friends' shared experiences in one query (RLS does the filtering):
--     supabase.from('experiences').select(SELECT).order('created_at')
--   Only friends' shared experiences:
--     supabase.from('experiences').select(SELECT).neq('user_id', myId)
--   Tell markers apart with row.user_id !== myId (show read-only details).
--   Photos: createSignedUrl(s) on a friend's photo paths works the same as for
--   your own. Friends cannot edit or delete anything.
--   Optional: supabase.rpc('can_view_experience', { p_experience_id: 5 })

-- ---------------------------------------------------------------------------
-- can_view_experience(id): the owner, or an accepted friend of the owner when
-- the experience is shared with friends. SECURITY DEFINER so it can look at
-- rows the caller's RLS would hide, without recursing into the policies.
-- ---------------------------------------------------------------------------
create or replace function public.can_view_experience(p_experience_id bigint)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(
    (select e.user_id = auth.uid()
            or (e.shared_with_friends and public.are_friends(e.user_id, auth.uid()))
       from public.experiences e where e.id = p_experience_id),
    false
  );
$$;

-- can_view_photo(object_name): may the caller read this Storage object?
-- Looks the object up by its key in photos.path.
create or replace function public.can_view_photo(p_object_name text)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.photos p
    where p.path = p_object_name
      and public.can_view_experience(p.experience_id)
  );
$$;

-- ---------------------------------------------------------------------------
-- experiences: friends may SELECT shared rows. Policies are OR'd together, so
-- the owner keeps full access through "experiences: own rows" (002).
-- ---------------------------------------------------------------------------
drop policy if exists "experiences: select friends shared" on public.experiences;
create policy "experiences: select friends shared" on public.experiences
  for select to authenticated
  using (shared_with_friends and public.are_friends(auth.uid(), user_id));

-- photos: friends may SELECT photo rows of experiences they can view.
drop policy if exists "photos: select friends shared" on public.photos;
create policy "photos: select friends shared" on public.photos
  for select to authenticated
  using (public.can_view_experience(experience_id));

-- Storage: friends may read (and so sign URLs for) those photo files.
drop policy if exists "experience-photos: select friends shared" on storage.objects;
create policy "experience-photos: select friends shared" on storage.objects
  for select to authenticated
  using (bucket_id = 'experience-photos' and public.can_view_photo(name));

-- ---------------------------------------------------------------------------
-- Req 18 fix: 003's can_comment_on lets any accepted friend comment on ANY of
-- the owner's experiences, including ones not shared. Comments should only be
-- possible where the friend can actually see the experience.
-- Same signature, so the comments policies and list_comments pick it up.
-- ---------------------------------------------------------------------------
create or replace function public.can_comment_on(p_experience_id bigint)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.can_view_experience(p_experience_id);
$$;

-- ---------------------------------------------------------------------------
-- Only signed-in users may call the helpers.
-- ---------------------------------------------------------------------------
revoke all on function public.can_view_experience(bigint) from public, anon;
revoke all on function public.can_view_photo(text)        from public, anon;
grant execute on function public.can_view_experience(bigint) to authenticated;
grant execute on function public.can_view_photo(text)        to authenticated;
