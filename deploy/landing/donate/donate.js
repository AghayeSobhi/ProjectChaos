// Loads donation wallets from /donate/wallets.json and renders them.
// To update wallet addresses on the server, edit /srv/landing/donate/wallets.json
// (mounted from deploy/landing/donate/wallets.json) and refresh the page.

(async () => {
	const target = document.getElementById('wallets');
	if (!target) return;

	let wallets;
	try {
		const res = await fetch('/donate/wallets.json', { cache: 'no-store' });
		wallets = await res.json();
	} catch (err) {
		target.innerHTML = '<p>Could not load wallet list.</p>';
		return;
	}

	target.innerHTML = '';
	for (const w of wallets) {
		const isPlaceholder = /^REPLACE_WITH_/.test(w.address);
		const el = document.createElement('div');
		el.className = 'wallet';
		el.innerHTML = `
			<h3>${w.symbol} — ${w.name}</h3>
			<code>${w.address}</code>
			<button data-addr="${w.address}" ${isPlaceholder ? 'disabled' : ''}>
				${isPlaceholder ? 'Not yet configured' : 'Copy address'}
			</button>
		`;
		target.appendChild(el);
	}

	target.addEventListener('click', (ev) => {
		const btn = ev.target.closest('button[data-addr]');
		if (!btn || btn.disabled) return;
		navigator.clipboard.writeText(btn.dataset.addr).then(() => {
			const orig = btn.textContent;
			btn.textContent = 'Copied!';
			setTimeout(() => { btn.textContent = orig; }, 1200);
		});
	});
})();
