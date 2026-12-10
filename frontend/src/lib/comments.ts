// Comments on experiences (Jal Maru, Sprint 3, Req 18).
//
// Backed by supabase/migrations/003_friendships_comments.sql:
//   - list_comments(experience_id) RPC returns oldest-first with author_username
//   - RLS lets accepted friends (and the owner) read/insert; errors raised there
//     surface here with readable messages.
import { supabase } from './supabase';

export type Comment = {
  id: number;
  experienceId: number;
  authorId: string;
  authorUsername: string;
  body: string;
  createdAt: string;
};

type CommentRow = {
  id: number;
  experience_id: number;
  author_id: string;
  author_username: string;
  body: string;
  created_at: string;
};

function fromRow(row: CommentRow): Comment {
  return {
    id: row.id,
    experienceId: row.experience_id,
    authorId: row.author_id,
    authorUsername: row.author_username,
    body: row.body,
    createdAt: row.created_at,
  };
}

export async function listComments(experienceId: number): Promise<Comment[]> {
  const { data, error } = await supabase.rpc('list_comments', { p_experience_id: experienceId });
  if (error) throw error;
  return (data ?? []).map((row: CommentRow) => fromRow(row));
}

export async function addComment(experienceId: number, body: string): Promise<Comment> {
  const trimmed = body.trim();
  if (!trimmed) throw new Error('Comment cannot be empty.');
  if (trimmed.length > 2000) throw new Error('Comment is too long (2000 character limit).');

  const { data, error } = await supabase
    .from('comments')
    .insert({ experience_id: experienceId, body: trimmed })
    .select('id, experience_id, author_id, body, created_at')
    .single();
  if (error) throw error;

  // Resolve the author's username so the new row looks like list_comments output.
  const { data: profile } = await supabase
    .from('profiles')
    .select('username')
    .eq('id', data.author_id)
    .maybeSingle();

  return fromRow({ ...data, author_username: profile?.username ?? 'You' });
}
