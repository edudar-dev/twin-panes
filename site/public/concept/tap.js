// What pointing at a part of a page shows in X-ray, for a finger, which can't point.

const PARTS = '.source-block, .banner-frame, .shot-frame';

/** A tap on a part of `page` marks it `on`, and takes the mark off the last one; a second tap does too. */
export function revealOnTap(page, isXRayOn) {
  page.addEventListener('click', ({ target }) => {
    if (!isXRayOn() || !matchMedia('(hover: none)').matches || target.closest('a')) return;
    const tapped = target.closest(PARTS), wasOn = tapped?.classList.contains('on');
    page.querySelectorAll('.on').forEach((part) => part.classList.remove('on'));
    if (tapped && !wasOn) tapped.classList.add('on');
  });
}
