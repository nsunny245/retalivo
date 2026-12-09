'use client';
export default function ErrorPage({reset}:{reset:()=>void}){return <main className="loading-state"><h1>Attendance is unavailable.</h1><p>Your last entry may already have been recorded. Retry it with the same request; do not assume it failed.</p><button className="button" onClick={reset}>Try again</button></main>}
