import { Analytics } from '@vercel/analytics/next';

export const metadata = {
  title: 'Void Cinema',
  description: 'Discover your next favorite movie',
};

export default function RootLayout({ children }) {
  return (
    <html lang="en">
      <body>
        {children}
        <Analytics />
      </body>
    </html>
  );
}
