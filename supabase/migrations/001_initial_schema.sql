-- SURGE initial schema
-- Run: supabase db push

-- ─── Extensions ───────────────────────────────────────────────────────────────
create extension if not exists "pg_trgm";

-- ─── Profiles ────────────────────────────────────────────────────────────────
create table profiles (
    id            uuid primary key references auth.users on delete cascade,
    created_at    timestamptz not null default now(),
    persona_id    text        not null default 'hype_man',
    preferred_mode text       not null default 'run',
    -- research
    research_variant  text,                          -- null | 'surge_active' | 'control'
    research_cohort   text,                          -- null | cohort identifier
    onboarding_complete boolean not null default false
);

alter table profiles enable row level security;

create policy "Users can read and update their own profile"
    on profiles for all
    using  (auth.uid() = id)
    with check (auth.uid() = id);

-- ─── Tracks ──────────────────────────────────────────────────────────────────
create table tracks (
    id               uuid primary key default gen_random_uuid(),
    created_at       timestamptz not null default now(),
    title            text        not null,
    artist           text        not null,
    bpm              int         not null,
    duration_seconds numeric     not null,
    genre            text        not null,
    mood             text        not null,
    energy_band      text        not null check (energy_band in ('low', 'medium', 'high')),
    key              text        not null,           -- e.g. 'Cm', 'F#maj'
    phrase_boundaries jsonb      not null default '[]',   -- [seconds, ...]
    compatible_modes  text[]     not null,
    storage_path     text        not null            -- Supabase Storage path
);

create index idx_tracks_bpm           on tracks (bpm);
create index idx_tracks_energy_band   on tracks (energy_band);
create index idx_tracks_compatible_modes on tracks using gin (compatible_modes);

alter table tracks enable row level security;
-- All authenticated users can read tracks
create policy "Authenticated users can read tracks"
    on tracks for select
    using (auth.role() = 'authenticated');

-- ─── Sessions ────────────────────────────────────────────────────────────────
create table sessions (
    id                   uuid primary key default gen_random_uuid(),
    user_id              uuid not null references profiles(id) on delete cascade,
    started_at           timestamptz not null,
    ended_at             timestamptz,
    mode                 text not null check (mode in ('run', 'cycle', 'drive')),
    duration_seconds     int,
    bpm_transition_count int  not null default 0,
    -- research fields
    research_variant     text,
    control_bpm          int,                        -- set for control condition
    -- survey
    survey_sent_at       timestamptz,
    survey_completed_at  timestamptz
);

create index idx_sessions_user_id   on sessions (user_id);
create index idx_sessions_started_at on sessions (started_at desc);

alter table sessions enable row level security;

create policy "Users can manage their own sessions"
    on sessions for all
    using  (auth.uid() = user_id)
    with check (auth.uid() = user_id);

-- ─── Hype Lines ──────────────────────────────────────────────────────────────
create table hype_lines (
    id          uuid primary key default gen_random_uuid(),
    created_at  timestamptz not null default now(),
    session_id  uuid references sessions(id) on delete set null,
    persona_id  text not null,
    mode        text not null,
    bpm         int  not null,
    character   text,                                -- DriveCharacter | null
    text        text not null,
    audio_url   text not null,                       -- Supabase Storage signed URL
    ttl_expires_at timestamptz not null
);

create index idx_hype_lines_session_id on hype_lines (session_id);
create index idx_hype_lines_ttl        on hype_lines (ttl_expires_at);

-- Auto-evict expired hype audio (pg_cron alternative: Modal scheduled job)
create or replace function delete_expired_hype_lines() returns void as $$
    delete from hype_lines where ttl_expires_at < now();
$$ language sql;

-- ─── Survey Responses ────────────────────────────────────────────────────────
create table survey_responses (
    id          uuid primary key default gen_random_uuid(),
    session_id  uuid not null references sessions(id) on delete cascade,
    user_id     uuid not null references profiles(id) on delete cascade,
    submitted_at timestamptz not null default now(),
    responses   jsonb not null                       -- arbitrary key-value from Precious's form
);

alter table survey_responses enable row level security;

create policy "Users can insert their own survey responses"
    on survey_responses for insert
    with check (auth.uid() = user_id);

-- Research admin role can read all survey responses (Precious)
create policy "Service role can read all responses"
    on survey_responses for select
    using (auth.jwt() ->> 'role' = 'service_role');

-- ─── Trigger: session complete → Edge Function ───────────────────────────────
-- Fires when ended_at is first set, to trigger survey email dispatch.
create or replace function notify_session_complete()
returns trigger as $$
begin
    if new.ended_at is not null and old.ended_at is null then
        perform
            net.http_post(
                url     := current_setting('app.edge_function_url') || '/session-complete',
                headers := jsonb_build_object(
                    'Content-Type', 'application/json',
                    'Authorization', 'Bearer ' || current_setting('app.service_role_key')
                ),
                body    := jsonb_build_object('session_id', new.id, 'user_id', new.user_id)
            );
    end if;
    return new;
end;
$$ language plpgsql security definer;

create trigger on_session_complete
    after update on sessions
    for each row execute procedure notify_session_complete();
