import { FormEvent, useEffect, useState } from "react";
import { supabase } from "../lib/supabase";

type Friendship = {
  id: number;
  friend_id: string;
  friend_username: string;
  status: "pending" | "accepted";
  direction: "incoming" | "outgoing";
  created_at: string;
};

export default function Friends() {
  const [friendships, setFriendships] = useState<Friendship[]>([]);
  const [username, setUsername] = useState("");
  const [loading, setLoading] = useState(true);
  const [loadError, setLoadError] = useState("");
  const [searchMessage, setSearchMessage] = useState("");
  const [searchIsError, setSearchIsError] = useState(false);
  const [busyId, setBusyId] = useState<number | null>(null);
  const [searching, setSearching] = useState(false);
  const [retryCount, setRetryCount] = useState(0);

  useEffect(() => {
    let cancelled = false;
    setLoading(true);
    setLoadError("");

    async function loadFriendships() {
      try {
        const { data, error } = await supabase.rpc("my_friendships");
        if (cancelled) return;
        if (error) {
          console.error("Loading friendships failed", error);
          setLoadError("Could not load your friends. Please try again.");
        } else {
          setFriendships((data as Friendship[] | null) ?? []);
        }
      } catch (error) {
        if (cancelled) return;
        console.error("Loading friendships failed", error);
        setLoadError("Could not load your friends. Please try again.");
      } finally {
        if (!cancelled) setLoading(false);
      }
    }

    void loadFriendships();
    return () => {
      cancelled = true;
    };
  }, [retryCount]);

  // Axel Bengoa (Sprint 3, Req 16): keep the Friends list live. When the other
  // person accepts (or declines / unfriends) on their side, Supabase Realtime
  // tells us and we reload, so the accepted list updates without a refresh.
  // Needs supabase/migrations/004 (adds friendships to supabase_realtime).
  useEffect(() => {
    const channel = supabase
      .channel("friendships-changes")
      .on(
        "postgres_changes",
        { event: "*", schema: "public", table: "friendships" },
        () => {
          reloadFriendships().catch((error) =>
            console.error("Refreshing friendships failed", error)
          );
        }
      )
      .subscribe();
    return () => {
      void supabase.removeChannel(channel);
    };
  }, []);

  async function reloadFriendships() {
    const { data, error } = await supabase.rpc("my_friendships");
    if (error) throw error;
    setFriendships((data as Friendship[] | null) ?? []);
  }

  async function handleSearch(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setSearchMessage("");
    setSearchIsError(false);

    const requestedUsername = username.trim();
    if (!requestedUsername) {
      setSearchMessage("Enter a username.");
      setSearchIsError(true);
      return;
    }

    setSearching(true);
    try {
      const { error } = await supabase.rpc("send_friend_request", {
        p_username: requestedUsername,
      });

      if (error) {
        setSearchMessage(error.message);
        setSearchIsError(true);
        return;
      }

      setSearchMessage(
        "Friend request sent."
      );
      setUsername("");
      await reloadFriendships();
    } catch (error) {
      console.error("Sending friend request failed", error);
      setSearchMessage("Could not send the friend request. Please try again.");
      setSearchIsError(true);
    } finally {
      setSearching(false);
    }
  }

  async function acceptRequest(friendship: Friendship) {
    setBusyId(friendship.id);
    setSearchMessage("");
    setSearchIsError(false);
    try {
      const { error } = await supabase.rpc("accept_friend_request", {
        p_request_id: friendship.id,
      });
      if (error) {
        setSearchMessage(error.message);
        setSearchIsError(true);
        return;
      }
      await reloadFriendships();
      setSearchMessage(`You and ${friendship.friend_username} are now friends.`);
    } catch (error) {
      console.error("Accepting friend request failed", error);
      setSearchMessage("Could not accept the friend request. Please try again.");
      setSearchIsError(true);
    } finally {
      setBusyId(null);
    }
  }

  async function declineRequest(friendship: Friendship) {
    setBusyId(friendship.id);
    setSearchMessage("");
    setSearchIsError(false);
    try {
      const { error } = await supabase.rpc("decline_friend_request", {
        p_request_id: friendship.id,
      });
      if (error) {
        setSearchMessage(error.message);
        setSearchIsError(true);
        return;
      }
      await reloadFriendships();
    } catch (error) {
      console.error("Declining friend request failed", error);
      setSearchMessage("Could not decline the friend request. Please try again.");
      setSearchIsError(true);
    } finally {
      setBusyId(null);
    }
  }

  const pending = friendships.filter(
    (friendship) => friendship.status === "pending"
  );
  const friends = friendships.filter(
    (friendship) => friendship.status === "accepted"
  );

  return (
    <main className="friends-page">
      <header className="friends-header">
        <div>
          <p className="friends-eyebrow">TripTrace community</p>
          <h1>Friends</h1>
        </div>
      </header>

      <section className="friends-search-card" aria-labelledby="find-friends-heading">
        <h2 id="find-friends-heading">Find a friend</h2>
        <form onSubmit={handleSearch} className="friends-search-form">
          <label htmlFor="friend-username">Username</label>
          <div className="friends-search-controls">
            <input
              id="friend-username"
              type="text"
              value={username}
              maxLength={50}
              placeholder="Enter a username"
              onChange={(event) => {
                setUsername(event.target.value);
                setSearchMessage("");
                setSearchIsError(false);
              }}
            />
            <button type="submit" disabled={searching}>
              {searching ? "Sending..." : "Send request"}
            </button>
          </div>
        </form>
        {searchMessage && (
          <p
            className={searchIsError ? "friends-message error" : "friends-message success"}
            role={searchIsError ? "alert" : "status"}
          >
            {searchMessage}
          </p>
        )}
      </section>

      {loading ? (
        <p className="friends-loading" role="status">Loading friends...</p>
      ) : loadError ? (
        <section className="friends-empty" role="alert">
          <p>{loadError}</p>
          <button type="button" onClick={() => setRetryCount((count) => count + 1)}>
            Try again
          </button>
        </section>
      ) : (
        <div className="friends-grid">
          <section className="friends-section" aria-labelledby="pending-heading">
            <div className="friends-section-heading">
              <h2 id="pending-heading">Pending</h2>
              <span>{pending.length}</span>
            </div>
            {pending.length === 0 ? (
              <p className="friends-empty">No pending friend requests.</p>
            ) : (
              <ul className="friends-list">
                {pending.map((friendship) => (
                  <li key={friendship.id} className="friends-list-item">
                    <div className="friends-avatar" aria-hidden="true">
                      {friendship.friend_username.charAt(0).toUpperCase()}
                    </div>
                    <div className="friends-person">
                      <strong>{friendship.friend_username}</strong>
                      <span>
                        {friendship.direction === "incoming"
                          ? "Sent you a friend request"
                          : "Friend request sent"}
                      </span>
                    </div>
                    {friendship.direction === "incoming" && (
                      <div className="friends-actions">
                        <button
                          type="button"
                          className="friends-accept"
                          disabled={busyId === friendship.id}
                          onClick={() => void acceptRequest(friendship)}
                        >
                          Accept
                        </button>
                        <button
                          type="button"
                          className="friends-decline"
                          disabled={busyId === friendship.id}
                          onClick={() => void declineRequest(friendship)}
                        >
                          Decline
                        </button>
                      </div>
                    )}
                  </li>
                ))}
              </ul>
            )}
          </section>

          <section className="friends-section" aria-labelledby="friends-heading">
            <div className="friends-section-heading">
              <h2 id="friends-heading">Friends</h2>
              <span>{friends.length}</span>
            </div>
            {friends.length === 0 ? (
              <p className="friends-empty">You haven't added any friends yet.</p>
            ) : (
              <ul className="friends-list">
                {friends.map((friendship) => (
                  <li key={friendship.id} className="friends-list-item">
                    <div className="friends-avatar" aria-hidden="true">
                      {friendship.friend_username.charAt(0).toUpperCase()}
                    </div>
                    <div className="friends-person">
                      <strong>{friendship.friend_username}</strong>
                      <span>Friend</span>
                    </div>
                  </li>
                ))}
              </ul>
            )}
          </section>
        </div>
      )}
    </main>
  );
}
