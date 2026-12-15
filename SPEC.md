# War — Platform Specification

**Status:** Living specification. `TODO.md` lists only the work not yet done.

Everything in this document is built.

This is the complete functional specification for the War platform. It describes *what the
system does*, not how any particular implementation achieves it. Concrete technology
choices live in the code and the README's Tech stack section, project layout and build commands
in `AGENTS.md`, and the work not yet done in `TODO.md`.

Request and response payload shapes are deliberately absent. They are settled during the
TDD/BDD cycle against the rules stated here.

---

## 1. Overview

War is a web-first, mobile-compatible social voting platform. Authenticated users take part
in **Wars** — themed campaigns where a set of contestants is ranked through head-to-head
binary matchups. The result is a crowd-sourced leaderboard driven by pairwise comparison.

Pairwise comparison forces deliberate choices and produces statistically stronger rankings
than single-click polls.

The system is **API-first**. One backend holds all business logic and is the sole authority
over what any identity may do. Every client — the default web UI, per-brand custom UIs, and
mobile apps — is thin: it renders what the API returns and submits user actions back
to it.

---

## 2. Goals & Non-Goals

### Goals

- One API layer serving web and mobile clients identically
- Multiple OAuth providers, each producing a unique, non-mergeable voter identity
- Campaigns configurable with image-rich or short-video contestants
- Free-form per-contestant bios, so a pageant and a primary are served by the same code
- Binary matchups served one at a time, with choices persisted in full
- A win-count leaderboard readable by anonymous and authenticated users alike
- A tamper-evident vote audit trail

### Non-Goals

- Live leaderboard updates — results refresh when the page loads, not while it is open
- Push notifications
- War creator moderation tools (removing voters, resetting votes)
- Vote tamper-detection analytics — the data is collected; no tooling analyses it
- Paid or promoted Wars
- Weighted votes; all voters are equal
- Changing a vote once cast
- Comments or reactions
- Linking multiple OAuth providers to one account
- Hosting or transcoding video — video contestants embed third-party players only
- Mixing images and video within one campaign
- ELO or Borda scoring; raw win counts only

---

## 3. Users & Roles

| Role | Capabilities |
|---|---|
| **Anonymous Visitor** | Browse and view rankings of public Wars; cannot vote |
| **Voter** | Authenticated; may join Wars, cast votes, view rankings, file abuse reports (§8.5) |
| **War Creator** | A Voter who created a specific War; manages it through its lifecycle. An Admin has the same powers over every War (below) |
| **Moderator** | An account-level role, granted by an Admin; holds the moderation capabilities: abuse-report review (§8.5), removing Wars, suspending and banning Voters, the War-creation kill switch, the moderation views of Wars and Voters, and the moderation entries of the moderation log (§6.6) |
| **Admin** | An account-level role, granted by another Admin; responsible for role assignment — granting and revoking Moderator and Admin on any Voter, with the role-change entries of the moderation log (§6.6) — and holding a War Creator's powers over every War, whoever created it (§6.1), with the owner-action entries of the moderation log. Implies no Moderator capability |

"War Creator" is a relationship to a particular War, not an account type. A Voter becomes
one by creating a War. **Moderator and Admin are account-level roles**, independent of any
particular War and of each other: neither includes the other. They stack freely with each
other and with War Creator — a Voter can hold either or both while
also creating Wars of their own. An Admin who wants the moderation capabilities grants
themselves Moderator. Holding Moderator does not, on its own, exempt a Voter's
own Wars from being reported by others; report visibility follows the Moderator role, not
War ownership.

An Admin's War Creator powers are not moderation: an Admin who is not a Moderator can edit,
publish, unpublish, clear the votes of, export and delete any War, but cannot suspend, ban,
remove or review reports. A Moderator who is not an Admin gets none of the War Creator powers
over Wars they did not create.

A Voter may act through any client interchangeably. Each is a different route to the same
identity, and the API is the sole authority over what that identity may do.

---

## 4. Domain Model

### 4.1 War

A named voting campaign, owned by its creator.

| Attribute | Notes |
|---|---|
| Title | Optional at the API level — a War is identified by its id, not its title, and creation and publishing both work without one. The default UI enforces a non-empty title as a soft requirement whenever it saves War metadata, but never blocks publishing on it. |
| Category | Optional; used for filtering |
| Status | `draft` → `published` → `closed` |
| Visibility | `public` or `unlisted`. Unlisted Wars appear in no public list but are otherwise used exactly like public ones (§6.1). |
| Media mode | `image` or `video`; fixed for the War's lifetime |
| End date | Optional; closes the War when reached |
| Theme | `arcade`, `fight_card`, or `scrapbook` (below); set by the creator, overridable per voter |
| Share image | Optional; a single 1200×630 image shown on the War's card and used as its link-preview thumbnail when shared outside the platform. Distinct from contestant media — one fixed-size image per War, not a set of responsive variants. |

A War is created as a draft. All configuration is editable in any status, by its creator
(or any Admin), always (§6.1). Its matchups exist as soon as it has contestants to generate them from — they
are not tied to publishing. Publishing makes the War reachable by anyone but its creator (and any Admin) and is
freely reversed by unpublishing (§6.1). Closing ends voting for good; rankings remain readable.

**Effective status.** An end date is enforced *lazily, on every read and write*. A War is
treated as closed the instant its end date passes, regardless of its stored status. A vote
cast one second later is rejected, and the War reports itself as closed. Every list and
filter agrees, moderation views included. A War past its end date is listed under closed and never
under published, whether or not its stored status has caught up. A scheduled task converges
the stored value, but correctness never depends on that task having run. A missed run
degrades query efficiency and reporting freshness only. The task is safe to run repeatedly
and concurrently. Each expired War is closed exactly once.

Expiry never publishes anything. A draft whose end date passes reads as closed to its creator,
to Admins and to Moderators. It stays invisible to everyone else, and it never appears in any public list.

### 4.2 Contestant

A participant in a War: a name, an optional bio, and media appropriate to the War's media
mode.

A bio supports a constrained set of formatting — emphasis, lists, links, and headings —
entered as plain text and rendered accordingly wherever a bio is shown; nothing else survives
rendering, so no other markup a bio contains can affect the page around it. It renders on the
vote page (§10.3) as well as the War's detail page, but never inside the tap-to-vote media
itself — reading it is never one gesture away from accidentally casting a vote. It is the
only per-contestant free text the platform carries — different campaigns describe contestants
in whatever prose fits.

### 4.3 Media Mode

A War declares at creation whether contestants are presented as **images** or as **embedded
video**. The mode is fixed and applies to every contestant.

| Mode | Contestant media | Presentation |
|---|---|---|
| `image` (default) | 1–10 ordered images; the first is primary | Two cards side by side, each browsable through that contestant's images |
| `video` | Exactly one embedded video | Two players; one plays, then the other |

**Mixed media within a War is not permitted.** A matchup pairing a video against a
photograph has no coherent presentation. Publishing fails if any contestant's media does not
match the War's mode.

Mode affects presentation only. Matchup generation, pair selection, side randomisation, vote
recording and ranking are identical in both modes.

### 4.4 Visual Theme

A War declares, at creation, which of the default UI's visual treatments its own pages —
detail, vote, and rankings — render in. Purely presentational: it changes none of voting,
ranking, scoring, or what data a contestant or matchup carries.

| Theme | Mood |
|---|---|
| `arcade` (default) | Arcade character-select screen — CRT scanlines, pixel type, a faceted VS badge |
| `fight_card` | Boxing/MMA event poster — condensed display type, diagonal banners, a ticket-stub card |
| `scrapbook` | Polaroid-and-washi-tape collage — handwritten accents, a marker-scrawled "vs." |

A voter may override a War's theme for themselves without changing what its creator chose or
what any other voter sees — see §10.4.

### 4.5 Matchup

An **unordered** head-to-head pairing of two contestants. A War with `n` contestants has
`n(n−1)/2` matchups. A contestant's matchups are generated the moment it's added, against every
other contestant present at that time, and removed if the contestant is (§6.1) — the full set
is always exactly what the current roster implies, not a one-time snapshot frozen at
publication.

A pairing has no direction: **A vs B and B vs A are the same matchup.** This is enforced
structurally by giving the two contestants a canonical order, so a mirrored duplicate
cannot exist and a voter cannot accumulate one vote for each side of the same pair.

Which contestant is *displayed* on which side is a separate, per-voter presentation concern
and carries no meaning.

### 4.6 Vote

A voter's pick in a matchup — **immutable and final**. One vote per voter per matchup,
structurally enforced. There is no supersede mechanism and no way to change a decided vote.

Each contestant carries two counters, maintained in the same transaction as the vote:

| Counter | Meaning |
|---|---|
| Win count | Votes where this contestant won |
| Appearance count | Votes cast on any matchup containing this contestant |

Because votes are immutable, both counters increase monotonically and never need
recomputation. They drive both pair selection and rankings.

### 4.7 Other entities

- **Voter** — an identity, unique per (provider, provider account id), carrying a display
  name and avatar where the provider supplies them.
- **War membership** — records that a voter has joined a War.
- **Refresh token** — a session credential, grouped into families (below).

---

## 5. Identity & Authentication

### 5.1 Sign-in

OAuth is the only way to sign in, across four providers: Google, Microsoft, Facebook, and
Twitter/X. Apple is designed for and reachable without structural change.

- Each (provider, provider account id) pair maps to exactly one voter
- Providers may not be linked to one another; the same person signing in through two
  providers is two voters
- First sign-in creates the voter; later sign-ins return the existing one

**No credential ever appears in a URL** — not in the path, query, or fragment. The callback
sets the refresh token as an `HttpOnly` cookie and redirects carrying nothing; the client
then exchanges that cookie for its first access token. A fragment is not sent to servers but
still lands in browser history and is readable by any script on the page, so one extra
request removes the exposure entirely.

The callback must exchange the provider's authorization code using the callback URL exactly
as the provider sent it, never a reconstruction carrying only the code. Providers send
additional parameters — at minimum an issuer identifier — that the exchange validates, so a
reconstructed URL fails.

**Every sign-in is bound to the browser that started it.** Alongside the anti-forgery state
value, each login attempt generates its own single-use secret — a *code verifier* — held
server-side in the same `HttpOnly` cookie manner, never exposed to page scripts. Only a
cryptographic derivative of it, the *code challenge*, accompanies the authorization request;
the verifier itself is presented at the code exchange, which proves the exchange comes from
the same client that began the flow. An intercepted authorization code is therefore useless
on its own. A verifier missing at the callback is treated exactly as a state mismatch, since
both cookies are set and cleared together and neither half is safe to exchange without the
other.

**Callback failures are distinguishable, and never surface an upstream library's internal
error text.** Checked in order, each short-circuiting the rest:

| Condition | Response |
|---|---|
| The provider reports an error (including a declined authorization) | Forbidden, carrying the provider's own reason verbatim |
| No authorization code present | Bad request |
| Anti-forgery state is missing or does not match | Bad request |
| The code exchange with the provider fails | Bad gateway |
| Otherwise | Redirect to the UI, no credential in the URL |

The provider-error check runs before the state check and does not require state to match:
nothing sensitive happens on that branch, and reporting the provider's actual reason is more
useful than reporting a coincidental mismatch. Failures *after* a successful exchange — the
voter upsert, token issuance — are this platform's own faults and are not laundered into
provider-flavoured errors.

Failure responses are returned directly rather than redirecting to a UI error page, with one
exception: a banned voter (§6.6) who completes the provider's flow is issued no session and is
sent to the UI carrying an indication that the account is banned, which the UI shows plainly
(§10.1).

### 5.2 Session tokens

A successful sign-in issues a short-lived **access token** (one hour) and a long-lived
**refresh token** (thirty days). Protected endpoints require the access token as a bearer
credential. Refresh tokens are stored hashed and never in plaintext, so they can be revoked.

The refresh cookie is `HttpOnly`, `Secure`, `SameSite=Lax`, and scoped to the auth path.
`Lax` is what makes refresh safe from cross-site forgery — browsers omit such cookies on
cross-site POST — and the API additionally rejects a refresh whose origin is not a
registered UI origin. `Strict` would break the cross-site top-level navigation the provider
performs on the way back.

**Rotation with reuse detection.** Every refresh invalidates the presented token and issues
a successor. Tokens are grouped into a *family* per sign-in session.

- Each token is single-use
- Presenting an **already-used** token means it leaked and two parties now hold it: the
  entire family is revoked immediately and the voter must sign in again
- Presenting a revoked or expired token fails
- Signing out revokes the whole family

Without reuse detection a stolen thirty-day token grants a year-round silent session with no
signal that anything is wrong. That is what makes rotation worth its complexity.

---

## 6. Platform Capabilities

The API is versioned, returns JSON only, renders no HTML, and holds no server-side session
state. It accepts requests from registered UI origins. List endpoints are cursor-paginated
with a bounded page size (1 to 100 entries); an out-of-range size or a malformed continuation
token is rejected as a bad request, never silently clamped. Create and edit requests with
malformed bodies — a wrong type, a missing required field, an over-long category — are
rejected with validation details naming each offending field.
The API publishes its own machine-readable contract, generated from its route definitions
rather than hand-maintained, so it cannot drift from the implementation; clients generate
their types from it.

### 6.1 Wars

Browse, create, read, update, publish, unpublish, and join. A War is never closed by request, only by its end date (§4.1).

**Browsing** is filterable by status and category. Absent an explicit request for the
caller's own Wars, the list **never** includes a draft War or an unlisted one, regardless
of any status filter supplied — asking for drafts returns an empty list rather than someone
else's. Being authenticated grants no extra visibility on its own. With no status filter at
all the default is published Wars only. Every caller inherits this scoping; no future entry
point can bypass it by forgetting to apply it.

**A voter may list their own Wars** across every status, drafts and unlisted included.
This requires authentication and is the only thing that widens visibility.

**Creation** requires nothing but an authenticated voter — title, category, visibility, media
mode, theme, and end date are all optional, with defaults (public, image mode, `arcade`). The
War is created as a draft owned by the authenticated voter and can be filled in afterward.

**Publishing is visibility, not a one-time step.** Only the creator, or an Admin, may toggle it — **Publish**
and **Unpublish** are the two directions of one reversible switch, at any time — `draft` and
`published` are reversible states, not a one-way gate. Publishing requires at least two
contestants; in video mode, every contestant must also have a validated video. A failed
publication leaves the War draft. Unpublishing requires nothing and does not touch any
matchup, vote, or contestant. In image mode a contestant may be published with no media at
all — voting and rankings render whatever media (if any) a contestant has. `closed` remains the one true
terminal state, reached only by its end date passing (§4.1, "Effective status") — nothing in this
reversible toggle affects it, and nothing reverses it: a closed War can be neither published nor
unpublished.

**A War not currently published is invisible to everyone but its creator and Admins**, exactly like a War
that has never been published: its detail, rankings, and vote pages report it as not found
(§10.5) to anyone else, the same response an actually-missing War produces, never a distinct
"this exists but is private" signal that would confirm its existence to someone it isn't meant
for. The creator can always reach it, in any state, and so can an Admin (below); a Moderator can open it on its War page, as any other War (§6.6).

**Unlisted Wars are reached by link, not by browsing.** Once published, anyone may view one
and read its rankings, signed in or not; any signed-in voter may join and vote, exactly as in
a public War. Unlisted limits discovery only, not access, and there is no invitation
mechanism.

**Joining** records the voter's membership. Voting requires it.

**A War is always editable by its creator, in any status.** Metadata, and a contestant's own
name/bio/media, never touch matchups or votes and are never restricted. Adding a contestant is
always safe — matchups generate for it against every existing contestant, and pair selection's
existing exposure-balancing (§6.3) already gives a late addition priority until it catches up,
no special-casing needed. Removing a contestant that has no votes on any of its matchups
likewise just removes them. Removing a contestant that **does** carry votes clears those
votes as part of removing it — scoped to that contestant's own matchups only, not the whole
War — and, like every destructive action on this page, asks for confirmation first, naming
what will be lost.

**An Admin may do to any War everything its creator can**, in every status — draft,
unlisted, published and closed: edit its details (title, category, visibility, theme, end
date, share image), add, edit, remove and reorder its contestants and their images, publish,
unpublish, clear its votes, delete and export it. For this an Admin can open and read someone
else's draft or unlisted War, which no one else can. This power attaches to the Admin role
alone: a Moderator has none of it, and holding any role never lets someone vote in, or join, a
War they otherwise couldn't. A War removed by a Moderator (§6.6) stays out of reach of
everyone, an Admin included. Each change an Admin makes to a War they did not create is
recorded in the moderation log (§6.6); on their own War, an Admin is simply its creator and
nothing is recorded. Exporting changes nothing, so it isn't recorded.

A failed change leaves no stored files behind, and replacing a share image keeps the old one until the new one is saved.

**Deletion** removes a War, its contestants, its media, its votes, and any reports filed
against it, entirely, in any status. Media means every stored file too, not just the record of
it, and the same holds when a creator removes a single contestant or image. Files are
reclaimed after the deletion itself succeeds. A failure there leaves an orphaned file, never a
half-deleted War. Only the creator, or an Admin, may delete, and confirmation is always
required first — this app's standard guard on anything that cannot be undone (§10.4).

**Clear Votes**, reachable by the creator (or an Admin) from the Edit page in any status, deletes every vote
cast in the War and resets every contestant's win and appearance counters to zero — the same
starting point as before anyone voted. Membership records are untouched: joining already
happens silently on every vote-page visit, so nothing about re-voting changes whether or not a
past membership row survives. This is a genuine, unrecoverable loss of vote history, applied
on explicit request — §2's tamper-evident audit trail goal does not extend to a creator's own
deliberate reset of their own War.

### 6.2 Contestants and media

Contestants may be added, updated and removed at any time, by its creator or an Admin only, in any status
(§6.1) — adding and updating are always unconditional; removing a contestant with votes on its
matchups clears those votes as part of removing it (§6.1).

**Images.** Up to ten per contestant, ordered, the first being primary. Uploads are rejected
if the War is in video mode, if no file is present, if the limit is exceeded, or if the bytes
are not a readable image. New images append; ordering is editable at any time (§6.1).

**Video.** Exactly one per contestant, rejected if the War is in image mode or the contestant
already has one. A creator can replace a video, with the previous one retained until its
replacement has passed validation. See §9.2 for validation.

### 6.3 Matchups and voting

Every voter is served **every pair** in the War, in a randomised order, and is never served a
pair they have already decided. When all pairs are decided, the endpoint reports completion.

A voter is under no obligation to finish. Unvoted pairs are simply absent from the data;
abandoning midway is expected, not penalised, and produces no record of any kind.

**Pair selection.** The next pair is the voter's undecided pair whose two contestants have
the **lowest combined appearance count**, ties broken by a per-voter deterministic shuffle
derived from the matchup and voter identities.

This keeps every contestant's appearance count near-equal across the War, which is what makes
raw win counts a correct ranking (§7). Without it, an over-shown contestant accumulates wins
purely from exposure. The shuffle must be *stable* — identical every time for a given voter —
so the sequence survives reconnects and device changes; a random function evaluated per
request would reshuffle on every call.

**Side randomisation.** Which contestant appears on the left is decided by the API, derived
from the same stable hash so a refresh does not swap the cards, and **the side shown is
recorded on the vote**. Position bias is real and measurable in pairwise voting; recording the
side is the only way the audit trail can ever detect it. Clients must render the order the API
returns and must never reorder it.

**Prefetch.** The response also names the media of the pair that *would* be served next, so
clients can warm it while the voter decides. It is advisory: because selection depends on
counters other voters are changing concurrently, the prefetched pair may not be the one
actually served. A miss costs a wasted request, never a wrong pair. In video mode it carries
poster images only — prefetching a second player for a matchup that may never be shown is
not worth it.

**Casting a vote.** The winner must be one of the pair's two contestants. The War must be
published by effective status, and the voter must have joined.

**A vote is final.** A second attempt naming the *same* winner succeeds and changes nothing —
this makes the endpoint idempotent without an idempotency key, so a client retrying after a
dropped connection succeeds rather than erroring. A second attempt naming a *different*
winner is rejected and changes nothing.

The vote insert and both counter increments occur in one transaction.

**Progress** is reported as the voter's decided count against the War's total pair count —
the full pair count, not a per-voter sample.

### 6.4 Rankings

A public leaderboard per War, readable without authentication for any published War, public
or unlisted.

Each row carries the contestant, its rank, its win count and its appearance count.
Appearances are shown for transparency: they let a viewer confirm contestants have been shown
comparably often, which is the assumption the ranking rests on.

Responses are cacheable for about thirty seconds, so many
concurrent viewers collapse to roughly one origin query per interval per edge location. Only
rankings of a War everyone can read are cacheable by shared caches; rankings of a draft or a
removed War, readable only by those entitled to them (§6.1, §6.6), are never stored.

### 6.5 Internal and scheduled operations

Endpoints reserved for the scheduler, never called by clients. They accept no user
credential, require a shared secret, are blocked at the edge for every other caller, and are
excluded from the published contract.

The only such task closes Wars whose end date has passed. It is idempotent — safe to run
repeatedly, concurrently, and after arbitrary delay — and changes no observable behaviour,
because effective status (§4.1) already treats those Wars as closed.

### 6.6 Administration

**Moderator** and **Admin** are independent account-level roles (§3). **Admin is for role
assignment and owner-level control of Wars; Moderator is for moderation only.** Granting or revoking either on a Voter is
an Admin-only operation; every other caller, Moderator included, is refused as forbidden.
A Voter cannot grant themselves a role, with one exception: an Admin may grant themselves
Moderator, keeping Admin, and may revoke their own Moderator role. A **role holder** below is a Voter
holding either role.

**The first Admin on a fresh deployment is created by a seed script**, run once at deploy
time against a designated Voter id — not through any API endpoint, since no Admin yet
exists to call one. Every Admin after that is granted by an existing
Admin; a first Moderator needs no bootstrap at all, since any Admin can grant that role the
moment one exists.

**An Admin should not remove their own Admin role.** Only another Admin should be able to.
Self-removal
risks leaving a deployment with no Admin at all, recoverable only by repeating the manual
bootstrap step above — a failure mode worth making structurally impossible rather than
merely discouraged, the same reasoning §8.1 gives for why a mirrored matchup pairing cannot
exist at all.

**Visibility.** A Moderator may view every War regardless of status — draft, unlisted, or
closed — and every Voter, including a Voter's own complete vote history (§8.3's audit
trail, otherwise kept for future tooling, surfaced here to a human instead). An Admin who is
not a Moderator may view every Voter and one Voter with all their Wars, to manage roles, and
may open any War, in any status, through the ordinary War routes to exercise a creator's powers
over it (§6.1), but not the moderation views of Wars. These two are the only ways visibility
scoping (§6.1's default scoping, and "a War not currently published is invisible to everyone
but its creator and Admins") is ever bypassed.

A Moderator can open any War on its ordinary War page and see its rankings there, whatever its
status or visibility, drafts and unlisted Wars of other Voters and removed Wars included; a
removed War is shown to them marked as removed, and to no one else at all. Holding a role never lets
someone vote in or join a War they otherwise couldn't; only an Admin's owner powers (§6.1) let
someone other than a War's creator edit it, so a Moderator opening a War gains no owner powers
over it, and no one can edit a removed War. Beyond the War page, the read-only moderation views
below cover:
- Moderator only: every War, filterable by status (including "removed") and by text matching
  its title or creator's name, with each War's count of unaddressed reports
- Moderator or Admin: every Voter, filterable to the suspended, the banned, or role holders,
  with how many Wars each created
- Moderator or Admin: one Voter with all their Wars
- Moderator only: one Voter's complete vote history, newest first: every matchup they
  decided, in whatever War, removed ones included

Every list is paged (§6). Reading never changes anything and writes
nothing to the moderation log. No view exposes how a Voter signs in.

**Remove a War** takes down a War a Moderator has moderated for cause. It is deliberately not
the same operation as a creator's own **Delete** (§6.1): Remove soft-deletes the War —
marked removed and hidden from everyone, including its own creator, but its row and its
votes persist — while hard-deleting its media outright. That means every stored copy of
every contestant image (the original and each variant) and the share image (the original
and its rendered copy). Keeping the War and its votes intact under the hood preserves the
audit trail (§8.3) for whatever the moderation was investigating. Only the media, typically
the reason for the removal, is actually reclaimed.

A removed War behaves as if it doesn't exist, everywhere, except to Moderators, who can still
open it, marked as removed. It can't be listed, voted on, edited, published, reported, or deleted, and
no one else can view it, not even its own creator or an Admin. A creator's
Delete can't erase what the moderation preserved. Removing is Moderator only; everyone else,
Admins who are not Moderators included, is refused as forbidden. Removing a War that doesn't exist or is already removed reports not found. The removal and its moderation log entry happen together. Media is reclaimed only
after the removal commits. If reclaiming fails, the War stays removed: an orphaned file costs
storage, not correctness.

**Suspend** and **Ban** are two severities of a Moderator acting against a Voter, not one:

| Action | Effect | Reversible |
|---|---|---|
| **Suspend** | Blocks creating new Wars from this point on. Existing Wars, votes, and the ability to vote in others' Wars are untouched. | Yes — unsuspend |
| **Ban** | Blocks sign-in entirely, and deletes every War this Voter created (§6.1's Delete — contestants, media, and votes, entirely) and every vote this Voter cast elsewhere, with every affected contestant's counters recomputed accordingly. | The block lifts on unban; deleted data does not come back, same as any other Delete |

A Ban is the only way a Voter's own cast votes are ever removed after the fact — an
intentional exception to §8.1's immutability, scoped to exactly this one moderation action,
because the alternative (an abusive Voter's votes standing forever) is worse than the
exception.

Suspend and Ban are Moderator only; everyone else, Admins who are not Moderators included, is
refused as forbidden. Neither can target the caller or any role holder: the role must first be
revoked by an Admin. A Suspended Voter's creation attempt is refused as forbidden, naming the
suspension. While the kill switch is on, its response wins instead. A Ban takes effect at
once: any session the Voter already holds stops working on their very next request, not when
it would have expired. No vote the Voter is casting at that moment survives the Ban, and a
role granted concurrently is never missed: if the target became a role holder first, the action is
refused as for any role holder. A Ban's data deletion and its moderation log entry happen together.
Reclaiming the deleted Wars' media follows afterwards, best effort, as with Remove a War.
Reports the banned Voter filed survive. Unban restores sign-in only.

**A global War-creation kill switch** rejects every War-creation request, from every Voter
including role holders, while enabled. No exceptions and no special-casing — an emergency stop is
only trustworthy if it actually stops everything. Nothing else is affected: existing Wars
keep running, voting continues, and disabling the switch requires the same Moderator capability
as enabling it. Any Moderator may read or set the switch. Everyone else, Admins who are not
Moderators included, is refused as forbidden. A refused creation attempt is reported as service unavailable, names War
creation as disabled, and counts against no rate limit. The switch is off until first set.
Its state is shared by every running API instance and survives restarts.

**An append-only moderation log** records every moderation action — Remove a War,
Suspend/unsuspend, Ban/unban, toggling the kill switch — every role grant or revoke by an
Admin, and every change (§6.1) an Admin makes to a War they did not create, naming
the War, with which role holder, the target, and when. Never edited or deleted, mirroring
votes' own immutability (§8.1), and for the same reason: several role holders may exist, and each
must be individually accountable for what they did. An action and its log entry stand or
fall together. If the entry can't be recorded, the action doesn't happen, and a refused
action records nothing. A Moderator can read the moderation entries, newest first, and an Admin the role-change
entries (grants and revokes) and the owner-action entries, newest first; a Voter holding both
reads all of them. Everyone else is refused as forbidden. The log is read a page at a time (§6); paging never skips or repeats an
entry, even when several entries share a timestamp.
Entries outlive their targets: deleting a War never removes or blocks on its log entries.
Each entry, as read, names the acting role holder and the target by their current display
name or title. A removed War still shows its title. A War since deleted outright shows no
title, but its entry remains.

---

## 7. Scoring

Contestants are ranked by **raw win count**, descending.

- Ties break by appearance count *ascending* — the same wins from fewer showings ranks higher
- Then alphabetically by name
- Contestants with no appearances are listed last, unranked
- Read from the maintained counters, never by scanning the vote history

### Why raw wins, and what it depends on

Every contestant appears in exactly `n − 1` pairs. If every voter decided every pair, every
contestant would have an identical appearance count, and ranking by win count, by win
percentage, or by any confidence-adjusted variant would produce the **identical order** —
percentages would be wins over a constant.

Voters abandon midway, and rankings are shown while a War is still published, so the data is
always partial. Partial data is not itself a problem: because pair order is randomised, every
contestant has equal *expected* exposure, and raw win count is unbiased.

The risk is variance, not bias. In a sparse early War one contestant may be shown thirty times
and another three by luck alone, and the over-shown one accumulates more wins for no merit.

**This is corrected at selection time, not display time.** Exposure-balanced pair selection
(§6.3) keeps appearance counts near-equal, restoring the equal-denominator condition that
makes raw wins exact. The alternative — random selection corrected by percentages or a
confidence bound at display time — was rejected: percentages let a 3-for-3 contestant outrank
a 320-of-400 one, and a confidence-adjusted sort displays a number that is not the sort key,
which reads as a bug.

Ranking therefore stays a plain, explainable count of head-to-heads won, and the correction
lives where it cannot be seen.

**Invariant worth monitoring.** Appearance counts should stay tightly clustered across a
War's contestants. A widening spread means selection is not balancing and the ranking's core
assumption is weakening.

---

## 8. Vote Integrity, Abuse Prevention & Audit

### 8.1 Votes are immutable

Vote history is append-only. No record is ever updated or deleted, and there is no supersede
mechanism. Three mechanisms together guarantee a voter cannot contribute conflicting votes on
one pairing:

| Mechanism | Prevents |
|---|---|
| Canonical contestant ordering within a matchup | A vs B and B vs A existing as separate matchups |
| One vote per voter per matchup, structurally enforced | Two votes by one voter on the same pair |
| Decided pairs excluded from selection | A voter being offered a decided pair again |

The first is the important one: it makes the failure mode structurally impossible rather than
merely guarded against. Since a mirrored pairing cannot exist, a voter cannot pick A in
"A vs B", later pick B in "B vs A", and leave both contestants with a win.

### 8.2 Non-votes are not recorded

A pair the voter never decided leaves **no trace** — no skip, no abstention, no timestamp. A
voter who loses connectivity, closes the tab, or simply stops is indistinguishable from one
who never reached that pair, and neither affects any counter.

There is consequently **no skip action anywhere in the platform**. The only way to leave a
pair undecided is to not vote on it.

### 8.3 Audit trail

Every vote retains the voter, the matchup, the winner, the side each contestant was shown on,
and the time. Because votes are immutable, this is a complete and tamper-evident record.

The recorded side exists specifically to make **position bias** measurable: if winners
correlate with the side they were displayed on, the ranking is picking up an interface
artefact rather than preference. That signal is unrecoverable if a client shuffles sides,
which is why the decision belongs to the API.

Retained for future audit tooling — coordinated voting, timing anomalies, position bias. The
tooling itself is out of scope.

### 8.4 Rate limiting

A pairwise voting platform is precisely the kind of thing people will script. The audit trail
lets abuse be *detected* after the fact; rate limiting makes it expensive up front.

Limits are enforced in **two layers**. The edge sheds volumetric abuse before it reaches the
origin; the API enforces per-identity limits the edge cannot see, because the edge does not
decode credentials.

| Scope | Limit | Keyed by |
|---|---|---|
| Vote casting | 60 / minute | Voter |
| Vote casting, sustained | 2,000 / day | Voter |
| Sign-in start | 10 / minute | Client address |
| Token refresh | 30 / minute | Client address |
| War creation | 10 / hour | Voter |
| Image upload | 100 / hour | Voter |

**Authenticated limits key on identity, not address.** Address-keyed limits punish shared
networks — a school or office voting in the same War would throttle each other — while barely
inconveniencing an attacker with a proxy pool.

The vote limit sits well above human pace: at roughly three seconds per decision a fast voter
reaches about twenty a minute, so the limit only bites on automation.

Throttled responses always carry a retry delay, which clients surface as a wait, never as a
failure. Where limit counters are held in process, effective limits scale with instance count
— acceptable while instance counts are fixed, and the reason the ceilings are conservative. A
shared counter store becomes necessary before autoscaling.

**Address-keyed limits apply only once the deployment's reverse-proxy hop count is
configured.** Behind a proxy the address the application sees is the proxy's, so until the
count is known the address limits are off rather than throttling every client as one
address. The count is a per-deployment setting that must be verified against the real
proxy chain before it is set (§11.2). Independently, the edge rate-limits all authentication
paths (§11.7).

### 8.5 Abuse reporting

Rate limiting (§8.4) catches scripted abuse; some abuse — spammed votes from a coordinated
group, inappropriate media — is only obvious to a human. Abuse reporting is that path: any
Voter (§3) can flag a War for a Moderator to review.

**Filing a report** requires nothing but an authenticated Voter and a War id — the Voter
need not have joined or voted in that War. A report carries a required, short text
explanation. A Voter may file any number of reports, including several against the same
War; reports are never deduplicated or merged.

| Attribute | Notes |
|---|---|
| War | The War being reported |
| Reporter | The Voter who filed it |
| Explanation | Required short text |
| Filed at | Timestamp |
| Addressed | Whether a Moderator has dealt with it; initially not |

**Reports accumulate; none is ever deleted individually** — a report is removed only as a
side effect of its War being deleted (§6.1). Short of that, each is independent —
addressing one leaves every other report on that War, or on any other War, untouched.

**Visibility is Moderator only.** A War's creator is never shown that their War was
reported, by whom, or why — reports are invisible to everyone except Moderators,
with no exception for the War's own creator. No notification is sent to anyone when a
report is filed, consistent with the platform carrying no push notifications (§2).

**Moderator capabilities**, refused as forbidden for anyone else, Admins who are not Moderators included:

- **List reports for a War** — every report against a given War id, newest first, each
  with its reporter, explanation, filed-at time, and addressed state.
- **List Wars with unaddressed reports** — every War carrying at least one report not yet
  addressed, each with its unaddressed-report count. This is the moderation
  queue: it is how a Moderator finds what still needs attention without checking
  every War.
- **Mark a report addressed** — a Moderator marks one report addressed. Addressing is final: an
  addressed report cannot be reopened.

---

## 9. Media Handling

### 9.1 Images

Uploaded images are **never served as uploaded**. On upload the platform validates type and
size (up to 10MB; JPEG, PNG, WebP), re-encodes to a modern format at three widths preserving
aspect ratio and never upscaling, **strips all metadata** — phone photos routinely carry GPS
coordinates and device identifiers — and retains the original privately so widths can be
changed later without re-uploading. Originals are never publicly reachable.

Before anything else, the image is **turned the way its camera says to show it**. Phone cameras
store the sensor's pixels with an orientation tag (any of the eight rotations and mirrorings)
rather than rotating the pixels, so the platform applies that tag to the pixels themselves. The
widths, aspect ratio and every stored version are those of the image as shown, and because the
tag is stripped with the rest of the metadata, no viewer can apply it a second time. An image
with no orientation tag is used as it is.

Wherever a contestant appears in a response it carries an **ordered media array**, its
contents depending on the War's media mode. Clients render what they are given and never
construct media URLs themselves. Each image carries its aspect ratio so clients can reserve
space before it loads, and the set of available widths so a client can let the browser choose.
A width is omitted when the source was narrower than it.

Processing is synchronous within the upload request; bulk uploads happen in draft, where
latency is tolerable.

**A War's share image (§4, §10.4) follows none of the above.** It is a single fixed 1200×630
image, not a set of responsive variants, and is stored as JPEG rather than the modern format
contestant media uses — chosen so the same asset works as both the in-app card thumbnail and
a third-party link-preview image without a second encoding, since not every external platform
that renders a link preview supports the modern format. Orientation, metadata stripping and a
privately retained original still apply: the image is turned upright before it is cropped.

**Why this matters.** Serving a multi-megabyte original to a phone showing two cards side by
side is simultaneously the worst experience and the largest line on the bandwidth bill — image
delivery is the dominant traffic driver for the whole platform. A small variant is typically
two orders of magnitude smaller than an unprocessed upload.

### 9.2 Embedded video

In video mode a contestant is one short video hosted **elsewhere**. The platform stores a
reference and never stores, transcodes, or serves video bytes.

Providers are a **short allow-list** — currently YouTube and Vimeo. Both expose a player with
a reliable playback-ended event, which sequential playback depends on. An arbitrary URL in a
frame gives no such event, and embedding arbitrary third-party origins is an exposure with no
upside. YouTube is embedded through its no-cookie domain, which suppresses tracking for
viewers who never press play.

**Validation happens at add time, not play time**, so a creator learns their video cannot be
embedded while still in draft rather than after voters hit a dead player mid-War. The URL is
parsed against the allow-list, the video is resolved through the provider's metadata endpoint
— a failure meaning private, deleted, or embedding-disabled — and the platform stores a
**provider and an identifier, never the submitted URL or an embed URL**. The client builds the
player URL from its own allow-list, so a compromised or mistaken stored value cannot cause an
arbitrary third-party frame to load.

YouTube metadata is resolved through YouTube Data API v3, including duration, privacy, and
embedding permission. Attaching a YouTube video requires a configured API key; a missing key
or an unavailable metadata service produces a clear temporary-service error and saves nothing.
Vimeo metadata is resolved through oEmbed; private, missing, or unembeddable videos are
rejected. Metadata requests have a short timeout and never fetch an arbitrary submitted host.
The API supplies an optional poster image for every video reference; clients do not derive
poster addresses.

An optional clip window lets a creator point at a segment of a longer video. Playback begins
at the chosen start and stops at the chosen end. Bounds are whole, nonnegative seconds:
the start must precede the full duration, and an end must follow the start without exceeding
that duration. Effective duration is end minus start when an end is supplied; without an
end, validation and the stored duration use the full video length. Both videos are prepared
at their clip starts when a matchup loads, including the second video while it waits for
playback. Starting or replaying a clip respects its chosen bounds.

| Limit | Value |
|---|---|
| Maximum effective duration | 60 seconds |
| Recommended | ≤ 20 seconds |

A video rejected while being attached or replaced shows the creator the API's own validation
message, never generic error copy — a clip over the maximum, for example, tells the creator
that its duration must not exceed 60 seconds.

**Video changes the economics of the platform.** An image matchup takes about three seconds
to decide; a video matchup takes up to twice the video length, since voters may vote or skip
early. At twenty seconds each that is about forty seconds per matchup — a 23-contestant War is roughly thirteen
minutes in image mode and nearly three hours in video mode.

Partial completion is already expected, so this breaks nothing, but a video War gathers votes
an order of magnitude more slowly per voter. Two consequences: exposure-balanced selection
matters far more, because far fewer pairs get decided; and video Wars should be created with
few contestants. The platform does not enforce a lower cap, but creation interfaces should
steer toward one.

**Availability is not guaranteed.** A third-party video can be deleted or made private after
validation. When a player reports it unavailable the client shows an unavailable state and
**still allows the vote** — blocking it would let one broken link stall every matchup that
contestant appears in.

---

## 10. Default Web UI

A **fully static** single-page application, built at compile time and served from a CDN. No
server-side rendering, no server. All data comes from the API at runtime; the UI contains no
business logic and performs no ranking arithmetic.

Access tokens are held **in memory only** — never in browser storage. The refresh token lives
in the `HttpOnly` cookie the API sets and is never readable by script.

Request and response types are **generated from the API's published contract**, not
hand-written, and regenerated by a documented command. Continuous integration fails if
regenerating produces a diff, so an API change this UI has not absorbed is caught before merge
rather than in staging. The same generated document drives the mocks acceptance tests run
against, so those tests exercise real shapes rather than believed ones.

### 10.1 Routes

| Route | Purpose | Authenticated |
|---|---|---|
| Home | Browse published public Wars | No |
| War detail | Overview and results — one merged, rank-ordered list, not a gallery plus a separate leaderboard; any published War, listed or unlisted | No |
| Vote | Binary matchup voting | Yes |
| Start a War | Asks for the media mode, creates an empty draft War and forwards to its Edit page | Yes |
| Edit War | Metadata, contestants and media, Publish/Unpublish, Clear Votes, and Delete, for any War the voter created, or any War at all for an Admin, any status | Yes |
| My Wars | The voter's own Wars, every status | Yes |
| Admin Dashboard | Every War and Voter, moderation actions, role assignment, the moderation log (§6.6); Moderator or Admin, each seeing only its own panels | Yes |
| Sign in | Provider selection | No |
| Auth callback | Exchanges the refresh cookie for a token, then returns the voter where they were going | No |

Routing is client-side; the hosting layer serves the application shell with a success status
for any unmatched path so deep links work. An unauthenticated visit to a protected route
redirects to sign-in carrying the intended destination, and returns there afterwards. An
authenticated visit to the Admin Dashboard by neither a Moderator nor an Admin redirects
Home instead — unlike a private War (§6.1), whether this route exists at all isn't
sensitive, so there is no need for a not-found-shaped response here. A way into the Admin
Dashboard appears in the navigation only for a Moderator or an Admin. The dashboard shows each
role only its own panels: a Moderator the Wars, the unaddressed reports queue, the Voters, the
kill switch and the moderation log's moderation entries; an Admin who is not a Moderator the
Voters and the moderation log's role-change and owner-action entries. The Admin Dashboard does not list Wars for an Admin who is not a Moderator. A Voter holding both sees every panel. A change to the viewer's own roles takes effect in the dashboard at once, without signing in again. Turning the War-creation kill switch on
from the dashboard asks for confirmation first, since it stops all creation. Turning it off
needs none. A banned Voter who tries to sign in is told plainly that the account is banned,
not shown a generic failure.

From the dashboard, a Moderator opens any War, on the War's own page, or any Voter, and an Admin any Voter, in a detail view of its own. Each detail view
has a stable address, so lists, the reports queue, and the moderation log can link to it.
- **Wars:** The War page shows a Moderator the War's reports and the Remove control. Remove a War, Suspend, and Ban each ask for confirmation. Ban's confirmation
  states plainly that it permanently deletes everything the Voter created and every vote they
  cast.
- **Reports:** a Moderator marks a War's reports addressed from the War's page (addressing is final).
- **Role controls** appear only to Admins, on any Voter's detail view, their own included.
  Revoking the Admin role asks for confirmation.
- **Moderation controls** (Suspend, Ban) appear only to Moderators.
- **Hidden controls:** the dashboard never offers an action the rules forbid. A Voter's own
  detail view has no Suspend, Ban, or revoke-Admin control, and a role holder's detail view
  has no Suspend or Ban control.

**Every route renders beneath a persistent navigation header**, rendered once by a shell
wrapping the whole route tree rather than added page by page — a page that forgets it is then
not a possible failure mode. Every route likewise renders above a persistent footer carrying
attribution, a link to the project's source repository, and a link to its guide for building
a War import file (§10.4).

### 10.2 Navigation

**A brand mark sits at the header's leading edge, before everything else, every
visitor's own fixed identity for the platform — not a War's** (§4.4's Theme is per-War;
this is deliberately not). It is a link to Home and needs no authentication to use — Home
itself needs none (§10.1) — so it renders identically whether or not the visitor is signed in.

Everything else's content depends only on whether the visitor is authenticated; there is no
partial or transitional state.

- **Anonymous:** the brand mark, plus sign-in only. No links to authenticated destinations —
  offering an action that only ends in a redirect is friction the header exists to remove.
- **Authenticated:** the brand mark, plus a single identity control (the voter's avatar and
  name) that opens a menu holding My Wars, Start a War, Import a War, the Admin Dashboard
  (Moderators and Admins only), and a sign-out control, always together — Home is not repeated in this menu, since the brand mark already covers it for
  every visitor. The control is closed by default, so the persistent header stays small
  regardless of how many destinations it holds. The open menu renders on an opaque or
  sufficiently translucent surface of its own, never the bare page behind it — a themed page
  can render a contestant's own media directly beneath the header, and menu text must stay
  legible against it regardless of what that background is.

**Start a War is a top-level action** within that menu, not something reached through My
Wars — the tradeoff being a second item rather than a leaner menu. My Wars remains a separate
destination for *reviewing* Wars.

Identity comes from the voter's profile, fetched once per session rather than per navigation.
A missing display name renders a fixed fallback, never a blank or the literal word "null". A
missing avatar renders no image and no placeholder. **If the profile fetch fails entirely, the
full menu still renders** — only the identity control's own label falls back. A failed profile
fetch never blocks navigation.

The current route is marked as such within the open menu; on a route the menu has no item
for, none is marked. The header is a labelled landmark so assistive technology can jump to
it. The menu follows the standard menu keyboard pattern: opening it moves focus to its first
item; the arrow keys move between items, wrapping at either end; Home and End jump to the
first and last; Escape closes it and returns focus to the control. It also closes on selecting
an item or clicking outside it. The sign-out control is a real button because it performs an
action rather than navigating.

### 10.3 Voting interface

Two contestant cards side by side.

- Cards show image (or, with no media, a Vote button) and name **only**; a contestant's bio renders in its own area outside the
  tap-to-vote media (below), as §4.2 requires
- Images use the width set the API supplies, sized for two cards sharing the viewport, so a
  phone downloads a small variant rather than a large one
- The War's title appears above both contestants inside the voting block in every layout,
  including stacked phones, polls without media, and image and video Wars. It uses the same
  heading size and weight as the results page.
- The title, card media, the two names, and the progress bar are capped to fit one viewport on a typical
  screen without scrolling — a card is never so tall that voting requires scrolling first. The
  page opens scrolled to the top of this block, past the persistent header, so it's the first
  thing a voter sees; the header remains reachable by scrolling back up
- Space is reserved from the supplied aspect ratio so cards do not shift as images load —
  layout shift under the tap target causes mis-votes
- The next pair's media is prefetched while the voter decides
- **The API decides left and right.** The order is rendered verbatim and never shuffled,
  sorted or reordered; doing so destroys the position-bias signal
- Tapping a card's media (or its Vote button) casts the vote; both cards disable while it is in flight, then the next pair
  loads automatically
- **Votes are final.** A voter is never served a decided pair, so there is no path back to
  one. A conflict — reachable only from a stale tab or double submit — advances rather than
  showing an error, because the vote it conflicts with is the voter's own
- A contestant with no media shows a Vote button in place of its media; when neither contestant has media, on a wide viewport the cards shrink to fit and the bios render directly below them.
- There is no skip or abstain control
- Once every matchup is voted, the voter is redirected straight to the War's results page
  (§10.4) — whether that happens because they just cast the final vote, or because they
  arrive at the vote page (fresh, or back from signing in) having already finished it

Clicking anywhere in a bio never casts a vote.
On a wide viewport, both contestants' bios render side by side below that block, reachable by
scrolling down past it. On a narrow (stacked) viewport, where the two cards are already
stacked to keep both visible without scrolling, each contestant's bio instead renders beside
its own card, in the width the stacked layout leaves spare; a long bio scrolls within its own
area there rather than growing the card or forcing the page itself to scroll before both
contestants are visible. In a video War, the narrow viewport shows no bios at all, so the
players get the full width; bios still render below the block on a wide viewport. Either way, the footer remains reachable by scrolling past everything
above it.

**Multiple images** are browsable within a card. Horizontal swipe browses; tap votes. **These
must not be confusable**: a gesture becomes a swipe past a small threshold, and a swipe never
casts a vote however it ends. A mis-fired vote is unrecoverable, so ambiguity resolves toward
swipe, never toward vote. Arrow controls accompany the indicators for pointer and keyboard
users, and the card remains a single tab stop. Non-primary images load lazily — a
90-contestant War with ten images each is thousands of objects, and eagerly loading both
cards' full sets would multiply per-matchup transfer roughly tenfold for images most voters
never look at.

**In video mode** (§9.2) both cards show their provider players when each matchup loads.
The first tries to start automatically with sound; the second is ready to play but waits.
When the first ends, the second tries to start automatically. A tap inside either provider
player starts that video and pauses the other if it is playing, retaining both players.
This also lets a voter skip ahead by tapping inside the second player. Each card shows one
media box: its player while present, otherwise its poster if available. The vote button
labels the contestant; no separate contestant name appears beneath the video.
Because side assignment is
already randomised per voter and recorded, which video plays first is randomised too and
recoverable from the same record — order-of-play bias is measurable with machinery that
already exists.

Both vote controls are visible and available throughout, including before either video has
finished; they are disabled only while a vote is being submitted. Voting stops both videos.
Once the second video has started, a replay control lets the voter restart from the first,
seeking to its clip start and pausing the second player. Replay retains both players.
There are no separate next-video or poster skip controls.
An unavailable video remains marked as unavailable; if the first is unavailable, the second
starts automatically.

**Autoplay is not guaranteed** — browsers block programmatic playback absent a user gesture,
and mobile browsers are stricter about how far one gesture carries. If starting either video
is refused, its provider player remains visible and waits for a tap inside it. The page adds
no play button or hint text. Provider-initiated playback, including a replay inside a player,
is recognised the same way as automatic playback and pauses the other video if necessary.
Players are created only for the current matchup and destroyed when it is replaced or a vote
is submitted.

### 10.4 Other pages and components

**Progress** shows decided against total pairs. For large Wars that number is high by design
and finishing is not expected; copy should frame progress as contribution rather than an
unfinished task, and must never imply a partial contribution is wasted.

**War detail is one page, not two — and one list, not two.** Results (rank, win count, appearance
count) are not a separate section below a contestant gallery; each result row carries that same
contestant's media and bio (§4.2) directly, in rank order, with unranked contestants at the bottom
marked by a dash. There is no separate "Results" heading and no separate gallery — the rank-ordered
list *is* the page. Results render exactly as returned, with no percentages computed or displayed; they are read when the page loads and do not update live.
Needs no authentication for any published War (§6.4).

Each row shows the contestant's media, bio, and a wins/appearances/win-share group, with the
rank marked directly on the media ("—" for unranked) rather than in a column of its own. Media
is smaller than on the vote card but never shrinks to a thumbnail: stacked above the bio on a
narrow or portrait viewport, beside it on a wide or landscape one, with the numbers always
beneath the bio. On a wide viewport the
list is capped in width and centered. A contestant with more than one image is browsable in
place with the same page-through controls as the vote card (§10.3), overlaid on the image so
a lone image and a browsable one occupy the same space. A contestant with no media (§6.1: media is optional)
shows no image at all in its row — never a placeholder standing in for the missing photo. Win
share is a bar sized to a contestant's raw wins relative to the leader's, never wins over
appearances — an appearance-normalized percentage is exactly what §7 rejects as a display value.
A bio, however long, always renders in full — there is no truncation and nothing to expand.

**The results page carries its own entry points, each conditional.** Its creator, and any Admin
on any War, sees an
**Edit** entry point there too, in any status — editing is never status-gated (§6.1) — offered
a second time from the page a creator is more likely to already be on, alongside the same
**Delete** affordance the Edit page itself carries (below). A large, centered **Vote** call to
action, set apart from the ordinary Edit/Delete/Export row rather than one item among them,
appears for a published War whenever there's a reason to tap it: an anonymous visitor (tapping
it sends them to sign in and back, the same as Home's own Vote link), or an
authenticated voter who hasn't yet cast every vote — returning them to where they left off.
Neither the Edit nor Delete affordance appears for a War that isn't the viewer's own, unless the viewer is an Admin; Vote
additionally requires the War to be published, and disappears once an authenticated voter has
cast every vote. In its place, at the top of the page, that voter sees a one-line notice —
"You've voted on every matchup — thank you!" — confirming there's nothing left to do here.

**Export**, available to a War's creator (and any Admin) on both its results page and its edit page regardless
of status, downloads a personal backup of the War's definition — title, category, visibility,
theme, media mode, share image, and each contestant's name, bio, and media — as a single file the creator can keep. It
carries no votes, rankings, or win counts; it exists to let a creator recreate a War, not to
report on one. Image media includes the image files; video media includes only its provider,
identifier, and clip window, with no video bytes or poster download.

**Import** reverses Export. Given a previously exported file, it creates a brand-new draft
War — metadata, share image, contestants, and their media — owned by the importing voter, entirely
independent of whatever War the export came from; nothing about the original is referenced or
affected. The file is validated in full before anything is created: a malformed or incomplete
file is rejected with one clear message and creates nothing at all. Once the new draft exists,
any later failure (a contestant, an image) leaves it in place with its error shown, rather than
discarding what already succeeded — the creator lands on its Edit page and finishes repairing
it by hand, the same way a draft abandoned right after Start a War is already just findable,
never lost. Older image-only backups remain importable. Imported videos are revalidated
through the same attachment rules, because provider availability may have changed since export.

**War cards** summarise a War: title, category, status, contestant count, creator's name where
known, and time remaining where an end date is set, topped by its share image when it has one
— no placeholder when it doesn't; the card simply carries no image slot rather than a generic
stand-in. Time remaining renders "Ended" at or past the end date, whole days rounded up at a
day or more, and whole hours rounded up below that with a one-hour floor — so a War ending in
minutes reads "1 hour" rather than "0 hours" or a misleading "1 day".

**Sorting, searching, and paging a War list** (Home and My Wars, below, share this exactly).
Sort orders: newest first (default), oldest first, expiring soonest (a War with no end date
sorts after every War that has one), and alphabetical by title (a War with no title, or a
title that is blank once whitespace is trimmed, sorts after every War that has one). Search is
a single free-text box, matched case-insensitively against anywhere in a War's title or its
creator's name — a War with no title, or a blank one, is only ever found by its creator's
name, never by an empty or whitespace match. Ten cards per page; **Next**/**Prev** step one
page at a time — there is no jump to an arbitrary page number and no total shown, since
counting a searched, sorted list is not free at any real scale. Changing the sort order or the
search text starts back at the first page.

**Theme switching.** A War's detail (which carries its results) and vote pages render in its
creator-chosen theme (§4.4) until the voter viewing them picks a different one from the theme control in the
persistent navigation header — reachable from every page, not just the themed ones. That pick
is remembered only on the device it was made on, independently per War — it is not part of
the voter's account, so it does not follow them to a different browser, and it never changes
what any other voter sees. Home, My Wars, Start a War, and sign-in are not themed by any single
War; they render in `arcade` until the voter picks a theme for those pages as a group,
remembered the same way. The navigation header itself always renders in whichever theme the
current page is showing.

**Home** browses published public Wars, sorted, searched, and paged as above. Its empty state
is **auth-aware**: an anonymous visitor is told to check back, since waiting or signing in
really are their only options; an authenticated voter is invited to create one and given a
link, because they are the one visitor who can *make* a published War exist. Telling them only
to check back is not merely unhelpful, it omits the one action they have.

Every War card on Home is already known to be published — that is the page's whole premise —
so the card does not repeat "published" as a status word; **My Wars** still shows status, since it
lists every status a War can hold (below). Instead each card carries two direct entry
points: **Vote**, going straight to the Vote page, and **Results**, going to the War detail
page (§10.1) for its overview and current standing — one merged page and one merged list, not a
leaderboard reached separately. Results is public and needs no authentication. Vote requires
an authenticated voter — an anonymous visitor who taps it is redirected to sign-in carrying
that destination and returned to it afterward, the same rule §10.1 states for any protected
route.

**Start a War** asks one question — the media mode (§4.3), which cannot change later — then
creates an empty draft and forwards straight to that draft's Edit page. Choosing video shows a
short note steering the creator toward few contestants and short clips (§9.2). There is no separate creation wizard and no review step;
everything about a draft, including publishing it, happens on the one page. Partway
abandonment (navigating away before the draft has a title, contestants, or is published) leaves
an unreachable-but-findable draft behind at no cost — My Wars finds it again.

**My Wars** lists every War the voter created, sorted, searched, and paged as above (newest
first by default), each as a full war card including status — a creator needs status at a
glance to tell a draft, published, or closed War apart. Selecting one opens its detail page.
Every card, regardless of status, additionally carries an edit affordance, since editing is
never status-gated (§6.1). This page adds no
resume affordance beyond that. Its header and its empty state both carry two entry points, not
one: Start a War, and Import a War (above).

**Editing** is one page covering everything a War needs: title, category, visibility (with a
one-line hint that unlisted means hidden from public lists but open to anyone with the link), theme,
end date, share image, each contestant's name, bio, and mode-appropriate media: images
(add, remove, reorder, up to the per-contestant cap), or one video attached or replaced by
URL with an optional clip window. Video Wars are created with an explicit mode choice and
a short recommendation to use few contestants. Editing also offers **Publish/Unpublish**,
**Clear Votes**, and **Delete**. There is no
fixed order to walk, and none of it is gated by status — a War the creator finished voting on
is exactly as editable as one they just created. Unsaved changes to the War's own details,
to any contestant's name and bio, and to the add-contestant form are kept while the creator
moves between those sections on the page. They are discarded only when the creator leaves the
page without saving (a contestant's unsaved changes also end once that contestant is saved). A contestant's bio is
written with formatting controls and a preview of how it will render. Saving confirms with a
brief notice, and a failed image removal or reorder shows an error. It is reachable from the creator's own My Wars
card or War detail page, and for an Admin from any War's detail page, and only for those: opened
any other way, anyone else sees whatever the War itself would show them (§6.1) — not found for a
War that isn't published, a plain "this isn't your War" for one that is, never a form they could
try to submit. An Admin's Edit page offers everything the creator's does.

**The share image** is set one of two ways, both reachable from the same metadata form: upload
a file directly, or generate one from the draft's own contestants — two of them chosen at
random, each shown only if they have at least one image, composited side by side with a
styled "VS" between them in the War's chosen theme, the same visual language the vote page's
own matchup divider already uses. Generating is a live preview a creator can re-roll for a
different random pair as many times as they like before committing to one; like every other
field on this form, neither an upload nor a generated preview takes effect until **Save** is
pressed, and either replaces whatever share image the War already had. A file uploaded that
isn't already 1200×630 is center-cropped to it rather than rejected — the same forgiving
treatment contestant images already get. Generating requires at least two contestants with an
image each; the control explains why it's unavailable rather than disappearing silently when
that isn't met.

**Pasting a War's own link elsewhere** (a chat app, a social post) shows that War's title and,
when it has one, its share image — the reason the share image exists at all (§4.1). A War with
no title or no share image falls back to a generic label and no image respectively, rather
than a blank or broken preview. This applies to the War's detail page specifically; other
pages under the same War (editing, voting) are not meant to be shared and carry no such
preview of their own.

**Delete** and **Clear Votes** act as §6.1 states, in any status. Both, like removing a
contestant that carries votes, ask for confirmation first, naming what will be lost, and are
visually distinguished from ordinary actions so a creator never mistakes a destructive choice
for a routine one.

**Publish** and **Unpublish** are the two directions of one toggle (§6.1). Publish is disabled with an inline reason until the War meets the API's own
requirements (at least two contestants, and a video for each contestant in video mode) — a client-side mirror of rules the API enforces
regardless, so a creator sees why before attempting it rather than only after a rejected
request. Unpublish requires nothing. Either action asks for confirmation first, naming what
changes (who can now reach it, or who no longer can). Confirming Publish takes the creator
straight to the War's vote page, since voting is what publishing opens; Unpublish stays on the
Edit page. A
failure the client-side check didn't catch (a race, a network error) shows the API's own
validation messages verbatim, never generic error copy — these are addressed to the creator,
and only the creator ever reaches them.

Both empty-state links to Start a War remain even though the header also carries one. An empty
state is a page's *entire* visible content at that moment, and the one visitor with something
to do there should find that action in the content rather than having to look away to the
header.

### 10.5 Errors

Handling is uniform across pages. The API client throws typed errors; pages render states.

| Condition | Presentation |
|---|---|
| Unauthenticated | Prompt to sign in, then redirect |
| War closed | "Voting is closed" |
| Not joined | Prompt to join |
| Not found | The War does not exist or was removed |
| Already voted | No message — advance silently |
| Rate limited | A wait, using the supplied delay. **Never presented as an error** |
| Validation, server error, network failure | Their own distinct messages |

**Refresh is single-flight.** Concurrent unauthenticated responses must trigger exactly one
refresh; other in-flight requests await it and retry. Firing several in parallel would rotate
the token repeatedly, and the losers would present an already-used token — which the API
treats as theft, revoking the family and signing the voter out. **A failed refresh is
terminal:** clear the token and redirect to sign-in. Never retry a refresh.

**Sign-out always succeeds from the voter's point of view.** It clears the in-memory token and
returns to anonymous navigation unconditionally. The server call is still attempted
best-effort, so a reachable API does revoke the family, but its outcome never gates, delays,
reverses, or surfaces the local effect, and is never retried. A voter who clicks sign out has
stated their intent; the client can honour it unilaterally. The plausible causes of that call
failing — a lost connection, an already-expired token — are exactly the cases where insisting
on confirmation would leave someone stuck looking signed in, which matters most on a shared
machine. This is the one action where the client's own state change is the entire contract and
the server call is a courtesy.

---

## 11. Infrastructure & Operations

Infrastructure is defined as code, and every environment change is applied by automated
pipeline — no manual console changes in staging or production. This section states
infrastructure by **role**; the products currently filling each role are named in the
README's Tech stack section, and operational detail lives in its Deployment and operations section.

| Role | Responsibility |
|---|---|
| **Edge** | DNS, TLS termination, CDN caching, web application firewall, rate limiting, DDoS mitigation |
| **Edge function** | Small request-time compute, used only where routing requires it |
| **Application platform** | Runs the API and hosts the default UI; owns path-based ingress |
| **Database** | Managed relational database with a connection pooler and automated backups |
| **Object storage** | Buckets for media and infrastructure state; state is locked while an operation runs |
| **Container registry** | Stores API images |
| **Scheduler** | Invokes endpoints on a recurring schedule |
| **Observability** | Log aggregation, metric alerting |

### 11.1 Environments

Two: **staging**, deployed on merge, and **production**, promoted manually after staging
smoke tests pass. Environments keep isolated deployments, buckets, hostnames and schedules.
Each environment has its own logical database and credentials; credentials for one environment
cannot read or write the other environment's database, including during migrations and tests.
Environments may share one physical database cluster, accepting shared outages and resource
contention.

### 11.2 Hosting shape

**A single deployment per environment** containing the API service. The default UI's static
output is hosted at the edge and deploys separately from the API. Required platform
capabilities:

- Path-based ingress across components, with per-rule control over whether the matched prefix
  is preserved or stripped
- Deploys gated on health checks. A deploy may briefly interrupt service; zero downtime is
  not required
- Pre-deploy hooks that abort the deployment on failure
- Encrypted environment variables injected at runtime

The database is reachable only from the application platform, never the public internet, with
automated daily backups and point-in-time recovery. A standby is not required: each
environment's database may run single-node, with backups and point-in-time recovery as the
protection against a node failure.

**Reverse-proxy hop count.** The API's address-keyed rate limits (§8.4) stay off until the
number of reverse-proxy hops in front of the application is configured per deployment.
The count must be verified against the real chain (edge, then platform ingress) before it
is set, since a wrong value either lets clients spoof their address or collapses them into
one.

### 11.3 Routing

| Path | Routed by | Target |
|---|---|---|
| Internal endpoints | Edge | **Blocked** except from the scheduler |
| API | Platform ingress | API service, prefix preserved |
| Media | Edge | Media bucket, prefix stripped, long-lived cache |
| Everything else | Edge | Default UI's static assets, with link-preview tags injected on War detail pages |

**The default UI serves its shell with a success status for unmatched paths** so deep
links work. Public media delivery permits only processed contestant images and War share images; private
originals remain unreachable independently of the edge firewall.

### 11.4 Caching

| Asset class | Policy |
|---|---|
| Hashed assets | Immutable, one year |
| Default UI shell | Short, self-healing on the next navigation |
| Contestant images | Immutable, one year |
| API responses | Per-endpoint; no store by default |

Content-hashed filenames mean asset URLs change on every deploy and never need invalidation;
the shell is served with a policy short enough that no purge is needed. The edge bypasses cache for API paths unless an endpoint sets its
own policy.

### 11.5 Pipelines

The API and the default UI share one application pipeline. It detects which project
changed and runs only that project's checks; deploy stages are gated on not being a pull
request. Infrastructure has its own pipeline.

- **Application (API and default UI):** detect changes → each changed project's checks, plus
  the generated-types check when either side of the API contract changed and the deploy
  script tests when those scripts changed → build the API image only when its source changed
  → deploy staging → smoke test → **manual gate** → deploy production → smoke test. The
  default UI is built once, and production receives the exact build staging validated. The
  API and the default UI deploy independently: each deploys only when its own side changed,
  so a UI-only change never touches the API deployment and an API-only change never
  redeploys the UI.
  - *API checks:* lint → typecheck → migrate → test.
  - *Default UI checks:* lint → typecheck → unit test → acceptance test → build.
  - The API image is identified by the content of the API source, so an unchanged API reuses
    the image already published. An image exists only for API source that passed its checks:
    publishing waits for them, and a deploy that needs an image whose checks did not run
    fails and says to run the pipeline manually, which forces every check.
  - After each production deploy, old API images are pruned, keeping those in use, one
    rollback image and the bootstrap image.
- **Infrastructure:** validate → plan → **manual gate** → apply shared → plan → apply
  staging → plan → **manual gate** → apply production. An apply runs only when its plan
  shows changes. A plan on a push to the main branch supersedes an older run's apply still
  waiting at a gate. A manual run validates and plans only. A pull request validates only:
  a plan needs credentials, and those are never available off the main branch (§11.6).

**Production promotes the exact API image staging validated; it is never rebuilt.** Approval
gates are a required-approval step tied to the environment itself, not a step inside a
pipeline, so a gate cannot be bypassed by editing a pipeline.

**Migrations run as a pre-deploy hook inside the deployment**, not as a pipeline stage, so a
failed migration aborts the deployment and never ships. They are ordered, recorded as applied, and roll back manually, with point-in-time recovery
as the backstop. The hook runs while the previous revision is still serving, so a migration
should be backwards-compatible; one that is not is allowed, at the cost of errors from the
previous revision until the deploy completes.

### 11.6 Secrets

Held as encrypted environment variables on the application platform, never in a repository,
and substituted into the deployment spec at deploy time. Credentials issued by a third party
(sign-in providers, object storage, the video metadata API) come from the CI secret store;
rotating one is updating the stored secret and triggering any deploy.

**No secret is readable off the main branch.** The CI secret store holds every secret only
in deployment environments that accept deployments from the main branch alone, so a pipeline
run for a pull request or any other branch can read none. Checks that run on pull requests
therefore use no secret, and a check over the pipeline definitions fails any job that reads a
secret without running in one of those environments.

Secrets the platform only needs to be random and shared between its own parts (the
session-signing secret and the internal-task secret) are generated by the infrastructure
tooling per environment and kept in its state, with no copy in the CI secret store. Each
deploy reads them from that state. Rotating one is regenerating it with an infrastructure
apply and then deploying the application. Until that deploy the scheduler and the API hold
different internal-task secrets, and a new session-signing secret signs every voter out once.

Every value with a localhost-shaped default **must have a startup guard that refuses to boot
when it is left at that default**, so a deployment can never silently fall back to a local URL
and redirect real users there after sign-in. The same guard refuses to boot when a signing
secret, the internal-task secret or the registered UI origins are left at their defaults, or
when a sign-in provider's credentials are missing.

Known limitation: platform-encrypted variables give encryption at rest but no versioning,
per-component access policy, or audit trail.

### 11.7 Monitoring

Resource, deployment, database utilization, availability and scheduled-task freshness are
monitored. The scheduled-task freshness signal comes from the watchdog endpoint in
§11.8.

| Signal | Threshold |
|---|---|
| API CPU / memory | Above 80% over 5 minutes |
| API restart loop | More than 3 in 10 minutes |
| Deploy failure | Any |
| Domain or TLS failure | Any |
| Database CPU, memory and disk utilization | Above 80% over 5 minutes |
| Public availability, including API and database health | Unhealthy for 2 minutes |
| Public health-check latency | Above 2 seconds over 5 minutes |
| Public TLS certificate expiry | Within 14 days |
| Stale scheduled task | No recent successful nightly run; unhealthy for 2 minutes |

Availability, health-check latency, certificate expiry and scheduled-task freshness are
monitored in both staging and production. Operators receive email alerts. Health-check
latency is a synthetic measurement, separate from request-level p99 latency.

**Edge protection** provides managed firewall rules in production, rate limiting on
authentication paths, always-on DDoS mitigation, and blocking of internal endpoints.

**Content security policy** is served on all UI documents with a **closed allow-list** of
frame sources — the only third-party origins the platform ever frames. Adding a video provider
means changing that policy, which is a reviewed infrastructure change. That is the intent: it
makes an arbitrary third-party embed impossible to introduce from application code or a stored
value alone, reinforcing the API storing a provider and identifier rather than a URL.

### 11.8 Scheduled tasks

**A scheduled task must never be the only thing standing between the platform and correct
behaviour.** If the scheduler never runs, the platform still behaves correctly and only its
stored state lags. War expiry is the worked example: the API evaluates end dates lazily on
every read and write, so a War is closed the instant it expires; the nightly task only
converges stored state.

Every task must be safe to run repeatedly, concurrently, and after arbitrary delay. Because
correctness never depends on it, a failed run is a housekeeping incident, not an outage;
monitoring alerts when the nightly task has no recent successful run (§11.7).

**Watchdog signal.** The API records when the close task last completed successfully; a run
that is rejected or fails records nothing. A public, unauthenticated, never-cached health
endpoint reports that state for an external uptime check to poll: it answers success, with
the time of the last success, while that time is within 49 hours (two consecutive missed
nightly runs plus an hour of slack), and answers service-unavailable otherwise, with the
time of the last success when one exists. It exposes nothing beyond that timestamp. A
brand-new environment has no recorded run, so the endpoint answers service-unavailable
until the first nightly run completes.

### 11.9 Operational constraints

Rules not visible in the infrastructure code; changing any needs a better reason than
tidiness. Procedures live in the README's Deployment and operations section.

- The application's identifier is set by hand per environment after any from-scratch apply;
  deploy pipelines read it from there.
- One pipeline writes to the application per environment, with one deploy for the API and
  one for the default UI. A newer release supersedes a deploy of the same side still waiting
  to run (at the production gate, for instance), and never one of the other side; that is
  safe because each deploy carries the whole of its side at that point (the API image and
  the deployment spec, or the single default UI build). Within an environment the API deploy
  waits for the default UI deploy and goes ahead unless it failed.
- Infrastructure creates the application with a placeholder image and ignores later spec
  changes; the deployment spec, not the infrastructure module, owns the running application.
- Each provider's redirect URI is registered by hand, per environment; nothing in the
  pipeline does this.

### 11.10 Out of scope

Multi-region deployment, canary deploys and traffic splitting, automated rollback on smoke
test failure, a dedicated secrets manager, autoscaling, read replicas, cost alerting, per-PR
preview environments, and scheduled tasks beyond expiry reconciliation.

---

## 12. Acceptance Tests

Behaviour is specified in the sections above. Its executable expression lives with the code
that implements it, never in this document — see `AGENTS.md`'s Specs section for where each
project's executable Gherkin lives.

Where a test and this document disagree, **this document is the contract** and the test is
wrong.
