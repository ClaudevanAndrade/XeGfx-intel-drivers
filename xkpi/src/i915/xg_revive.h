/* SPDX-License-Identifier: MIT */
/* When to start a GPU again that i915 has given up on ("wedged"): at once, then after 5 and after 20 seconds, and no more
 * than `max` times in ten minutes, so that a GPU that is really gone is left alone. No kernel calls: tools/tests has it. */
#ifndef XG_REVIVE_H
#define XG_REVIVE_H
#define XG_REVIVE_WINDOW	600000ull	/* ms */

struct xg_revive {
	unsigned int tries;		/* in this window */
	unsigned long long first;	/* ms: when the window began */
};

/* ms to wait before the next try, or -1: no more for now */
static inline long
xg_revive_next(struct xg_revive *r, unsigned long long now, unsigned int max)
{
	static const long wait[] = { 0, 5000, 20000 };
	const unsigned int n = sizeof(wait) / sizeof(wait[0]);

	if (r->tries != 0 && now - r->first > XG_REVIVE_WINDOW)
		r->tries = 0;
	if (r->tries >= max)
		return (-1);
	if (r->tries == 0)
		r->first = now;
	return (wait[r->tries++ < n ? r->tries - 1 : n - 1]);
}
#endif
