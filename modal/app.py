"""
SURGE Modal app
- Scheduled cleanup of expired hype audio
- BPM analysis job for newly uploaded tracks (phrase boundary detection)
- Research data export (runs nightly for Precious)
"""

import modal
import os

app = modal.App("surge")

supabase_secret = modal.Secret.from_name("surge-supabase")


# ─── Image ───────────────────────────────────────────────────────────────────

analysis_image = (
    modal.Image.debian_slim()
    .pip_install(
        "supabase==2.4.0",
        "librosa==0.10.1",
        "numpy==1.26.4",
        "scipy==1.13.0",
        "httpx==0.27.0",
    )
)


# ─── Phrase boundary detection ───────────────────────────────────────────────

@app.function(
    image=analysis_image,
    secrets=[supabase_secret],
    timeout=120,
    retries=2,
)
def analyse_track(track_id: str, storage_path: str) -> list[float]:
    """
    Downloads a track from Supabase Storage, detects beat/phrase boundaries
    using librosa, and writes them back to the tracks table.
    """
    import librosa
    import numpy as np
    from supabase import create_client

    sb = create_client(os.environ["SUPABASE_URL"], os.environ["SUPABASE_SERVICE_ROLE_KEY"])

    # Download audio
    audio_bytes = sb.storage.from_("tracks").download(storage_path)
    import io
    y, sr = librosa.load(io.BytesIO(audio_bytes), sr=None, mono=True)

    # Beat tracking
    tempo, beat_frames = librosa.beat.beat_track(y=y, sr=sr, units="frames")

    # Convert beat frames to seconds
    beat_times = librosa.frames_to_time(beat_frames, sr=sr)

    # Select phrase boundaries: every 8th beat (approx 2 bars at most tempos)
    phrase_times = beat_times[::8].tolist()

    sb.table("tracks").update({"phrase_boundaries": phrase_times}).eq("id", track_id).execute()

    return phrase_times


# ─── Hype audio cleanup ──────────────────────────────────────────────────────

@app.function(
    image=modal.Image.debian_slim().pip_install("supabase==2.4.0"),
    secrets=[supabase_secret],
    schedule=modal.Period(minutes=5),
)
def cleanup_expired_hype():
    """Deletes hype_lines rows and Storage objects past their TTL."""
    from supabase import create_client
    from datetime import datetime, timezone

    sb = create_client(os.environ["SUPABASE_URL"], os.environ["SUPABASE_SERVICE_ROLE_KEY"])

    now = datetime.now(timezone.utc).isoformat()
    expired = (
        sb.table("hype_lines")
        .select("id, audio_url")
        .lt("ttl_expires_at", now)
        .execute()
        .data
    )

    if not expired:
        return

    ids = [row["id"] for row in expired]

    # Delete Storage objects
    paths = [f"hype/{row_id}.mp3" for row_id in ids]
    sb.storage.from_("hype-audio").remove(paths)

    # Delete DB rows
    sb.table("hype_lines").delete().in_("id", ids).execute()

    print(f"Cleaned up {len(ids)} expired hype lines")


# ─── Research data export ────────────────────────────────────────────────────

@app.function(
    image=modal.Image.debian_slim().pip_install("supabase==2.4.0", "pandas==2.2.2"),
    secrets=[supabase_secret],
    schedule=modal.Cron("0 2 * * *"),   # 02:00 UTC daily
)
def export_research_data():
    """
    Exports sessions + survey_responses for research participants to a
    timestamped CSV in Supabase Storage bucket 'research-exports'.
    Precious's Next.js dashboard reads from this bucket.
    """
    import pandas as pd
    import io
    from datetime import datetime, timezone
    from supabase import create_client

    sb = create_client(os.environ["SUPABASE_URL"], os.environ["SUPABASE_SERVICE_ROLE_KEY"])

    sessions = (
        sb.table("sessions")
        .select("*, profiles!inner(research_variant, research_cohort)")
        .not_("profiles.research_variant", "is", None)
        .execute()
        .data
    )

    if not sessions:
        print("No research sessions to export")
        return

    responses = (
        sb.table("survey_responses")
        .select("*")
        .in_("session_id", [s["id"] for s in sessions])
        .execute()
        .data
    )

    df_sessions  = pd.DataFrame(sessions)
    df_responses = pd.DataFrame(responses) if responses else pd.DataFrame()

    timestamp = datetime.now(timezone.utc).strftime("%Y%m%d_%H%M%S")
    buf = io.BytesIO()

    with pd.ExcelWriter(buf, engine="openpyxl") as writer:  # type: ignore
        df_sessions.to_excel(writer, sheet_name="sessions", index=False)
        if not df_responses.empty:
            df_responses.to_excel(writer, sheet_name="survey_responses", index=False)

    buf.seek(0)
    path = f"exports/surge_research_{timestamp}.xlsx"
    sb.storage.from_("research-exports").upload(path, buf.read(), {"content-type": "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"})
    print(f"Exported research data to {path}")
