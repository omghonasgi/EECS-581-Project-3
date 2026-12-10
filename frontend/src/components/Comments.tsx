// Comments.tsx
//
// Owner: Jal Maru - Requirement 18 (comment on a friend's shared experience).
//   Mounted inside ExperienceDetails. Shows comments for the experience and
//   lets the viewer add one. RLS from migration 003 enforces "accepted friends
//   or the owner only"; we surface the error if the viewer isn't allowed.

import { FormEvent, useEffect, useState } from 'react';
import { addComment, listComments, type Comment } from '../lib/comments';

type CommentsProps = {
  experienceId: number;
};

const MAX_BODY = 2000;

function formatWhen(iso: string): string {
  const d = new Date(iso);
  if (Number.isNaN(d.getTime())) return '';
  return d.toLocaleString(undefined, { dateStyle: 'medium', timeStyle: 'short' });
}

export default function Comments({ experienceId }: CommentsProps) {
  const [comments, setComments] = useState<Comment[]>([]);
  const [loading, setLoading] = useState(true);
  const [loadError, setLoadError] = useState('');
  const [body, setBody] = useState('');
  const [submitting, setSubmitting] = useState(false);
  const [submitError, setSubmitError] = useState('');

  // Reload whenever the experience changes (user picks a different marker).
  useEffect(() => {
    let cancelled = false;
    setLoading(true);
    setLoadError('');
    listComments(experienceId)
      .then((rows) => {
        if (!cancelled) setComments(rows);
      })
      .catch((error) => {
        console.error('Loading comments failed', error);
        if (!cancelled) setLoadError('Could not load comments.');
      })
      .finally(() => {
        if (!cancelled) setLoading(false);
      });
    return () => {
      cancelled = true;
    };
  }, [experienceId]);

  async function handleSubmit(e: FormEvent<HTMLFormElement>) {
    e.preventDefault();
    const trimmed = body.trim();
    if (!trimmed) {
      setSubmitError('Comment cannot be empty.');
      return;
    }

    setSubmitting(true);
    setSubmitError('');
    try {
      const newComment = await addComment(experienceId, trimmed);
      setComments((current) => [...current, newComment]);
      setBody('');
    } catch (error) {
      console.error('Posting comment failed', error);
      const message = error instanceof Error ? error.message : '';
      // RLS blocks non-friends at insert with a "new row violates" style error.
      setSubmitError(
        /row-level security|violates|policy/i.test(message)
          ? 'Only accepted friends of the owner can comment.'
          : 'Could not post your comment. Please try again.'
      );
    } finally {
      setSubmitting(false);
    }
  }

  return (
    <section className="experience-details-section experience-comments">
      <h3>Comments{comments.length > 0 && ` (${comments.length})`}</h3>

      {loading && <p className="experience-details-muted">Loading comments...</p>}
      {loadError && <p className="experience-details-delete-error" role="alert">{loadError}</p>}

      {!loading && !loadError && (
        <>
          {comments.length === 0 ? (
            <p className="experience-details-muted">No comments yet.</p>
          ) : (
            <ul className="comment-list">
              {comments.map((comment) => (
                <li key={comment.id} className="comment-item">
                  <div className="comment-meta">
                    <span className="comment-author">{comment.authorUsername}</span>
                    <span className="comment-when">{formatWhen(comment.createdAt)}</span>
                  </div>
                  <p className="comment-body">{comment.body}</p>
                </li>
              ))}
            </ul>
          )}

          <form className="comment-form" onSubmit={handleSubmit}>
            <label htmlFor={`comment-body-${experienceId}`} className="sr-only">
              Add a comment
            </label>
            <textarea
              id={`comment-body-${experienceId}`}
              className="comment-input"
              value={body}
              onChange={(e) => {
                setBody(e.target.value);
                if (submitError) setSubmitError('');
              }}
              maxLength={MAX_BODY}
              placeholder="Add a comment..."
              rows={2}
              disabled={submitting}
            />
            <div className="comment-form-row">
              <span className="comment-count">{body.length}/{MAX_BODY}</span>
              <button
                type="submit"
                className="primary-button comment-submit"
                disabled={submitting || !body.trim()}
              >
                {submitting ? 'Posting...' : 'Post'}
              </button>
            </div>
            {submitError && (
              <p className="experience-details-delete-error" role="alert">{submitError}</p>
            )}
          </form>
        </>
      )}
    </section>
  );
}
