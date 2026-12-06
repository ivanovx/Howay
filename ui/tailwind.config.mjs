/** @type {import('tailwindcss').Config} */
export default {
  content: ['./src/**/*.{astro,html,js,ts}'],
  theme: {
    extend: {
      colors: {
        ink: '#12303A',
        paper: '#F5F7F2',
        leaf: '#2F6F5E',
        mist: '#E3EBE4',
        marigold: '#F0B429',
      },
      fontFamily: {
        display: ['Literata', 'Georgia', 'serif'],
        sans: ['Onest', 'system-ui', 'sans-serif'],
      },
    },
  },
};
