-- Storage bucket RLS policies

-- ─── tracks bucket ───────────────────────────────────────────────────────────
-- Authenticated users can download tracks; only service role can upload.

create policy "Authenticated users can download tracks"
    on storage.objects for select
    using (
        bucket_id = 'tracks'
        and auth.role() = 'authenticated'
    );

create policy "Service role can manage tracks"
    on storage.objects for all
    using (
        bucket_id = 'tracks'
        and auth.jwt() ->> 'role' = 'service_role'
    )
    with check (
        bucket_id = 'tracks'
        and auth.jwt() ->> 'role' = 'service_role'
    );

-- ─── hype-audio bucket ───────────────────────────────────────────────────────
-- Edge Functions write hype audio (service role). App reads via signed URLs.
-- Signed URLs bypass RLS by design, so only upload needs a policy.

create policy "Service role can manage hype audio"
    on storage.objects for all
    using (
        bucket_id = 'hype-audio'
        and auth.jwt() ->> 'role' = 'service_role'
    )
    with check (
        bucket_id = 'hype-audio'
        and auth.jwt() ->> 'role' = 'service_role'
    );

-- ─── research-exports bucket ─────────────────────────────────────────────────
-- Only service role (Modal job) writes; service role reads for Precious's dashboard.

create policy "Service role can manage research exports"
    on storage.objects for all
    using (
        bucket_id = 'research-exports'
        and auth.jwt() ->> 'role' = 'service_role'
    )
    with check (
        bucket_id = 'research-exports'
        and auth.jwt() ->> 'role' = 'service_role'
    );
