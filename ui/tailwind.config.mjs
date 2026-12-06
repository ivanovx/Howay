/** @type {import('tailwindcss').Config} */
export default {
  content: ['./src/**/*.{astro,html,js,ts}'],
  theme: {
    extend: {
      colors: {
        ink: '#201D2B',
        paper: '#F7F5F3',
        leaf: '#2458C7',
        mist: '#ECE9F5',
        marigold: '#6243EF',
      },
      fontFamily: {
        display: ['Literata', 'Georgia', 'serif'],
        sans: ['Onest', 'system-ui', 'sans-serif'],
      },
      boxShadow: {
        card: '0 20px 70px -35px rgb(34 32 30 / 32%)',
      },
    },
  },
};
