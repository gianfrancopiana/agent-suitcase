// The small desktop: a click on an app or on a window brings the window to the front.
addEventListener('DOMContentLoaded', () => {
  const stage = document.querySelector('.stage');
  stage.addEventListener('click', ({ target }) => {
    const app = target.closest('[data-win]');
    const win = app ? stage.querySelector(`.${app.dataset.win}`) : target.closest('.win');
    if (!win) return;
    stage.querySelector('.front').classList.remove('front');
    win.classList.add('front');
    for (const button of stage.querySelectorAll('[data-win]')) {
      button.ariaPressed = win.classList.contains(button.dataset.win);
    }
  });
});

// Small animations. Without this file, or with reduced motion, the page shows everything at once.
(() => {
  if (!('IntersectionObserver' in window) || matchMedia('(prefers-reduced-motion: reduce)').matches) return;
  document.documentElement.classList.add('js');

  addEventListener('DOMContentLoaded', () => {
    const typed = document.querySelector('.typed');
    const text = typed.textContent;
    typed.textContent = '';

    const type = (n) => {
      typed.textContent = text.slice(0, n);
      if (n < text.length) setTimeout(type, 38 + (n * 29) % 45, n + 1);
    };

    // Play each picture one time, when enough of it is in view.
    const seen = new IntersectionObserver((entries) => {
      for (const { isIntersecting, target } of entries) {
        if (!isIntersecting) continue;
        seen.unobserve(target);
        target.classList.add('in');
        if (target.contains(typed)) setTimeout(type, 450, 1);
      }
    }, { threshold: 0.4 });
    document.querySelectorAll('[data-show]').forEach((el) => seen.observe(el));

    // Stop the running tasks when nobody can see them.
    const view = new IntersectionObserver((entries) => {
      for (const { isIntersecting, target } of entries) target.classList.toggle('away', !isIntersecting);
    });
    document.querySelectorAll('.stage, .tasks').forEach((el) => view.observe(el));
  });
})();
