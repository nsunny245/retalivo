'use client';
export default function ErrorPage({reset}:{reset:()=>void}){return <main id="main" className="loading-state"><h1>Your workspace couldn’t load.</h1><p>Your records have not been changed. Try again in a moment.</p><button className="button" onClick={reset}>Try again</button><a href="/sign-in">Return to sign in</a></main>}
