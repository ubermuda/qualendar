// Run before first paint on both the app and the static guides.
try {
    const saved = localStorage.getItem('theme');
    if (saved === 'dark' || saved === 'light') {
        document.documentElement.dataset.preference = saved;
    }
} catch {
    // Storage can be unavailable in private browsing.
}
