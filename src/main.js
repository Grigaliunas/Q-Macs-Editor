import './styles.css';

const gallery = document.querySelector('[data-gallery]');

if (gallery) {
  const image = gallery.querySelector('[data-gallery-image]');
  const tabs = [...gallery.querySelectorAll('.gallery-tab')];

  tabs.forEach((tab) => {
    tab.addEventListener('click', () => {
      tabs.forEach((candidate) => candidate.classList.remove('active'));
      tab.classList.add('active');
      image.src = tab.dataset.image;
      image.alt = tab.dataset.alt;
    });
  });
}
