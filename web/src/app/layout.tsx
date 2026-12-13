import type { Metadata, Viewport } from "next";
import { IBM_Plex_Sans_Thai, IBM_Plex_Sans_Thai_Looped } from "next/font/google";
import { AuthProvider } from "@/components/auth-provider";
import { AppDock } from "@/components/app-dock";
import { CapacitorBridge } from "@/components/capacitor-bridge";
import { LanguageProvider } from "@/components/language-provider";
import { MealCaptureProvider } from "@/components/meal-capture-context";
import { ThemeProvider } from "@/components/theme-provider";
import { KinWhyDataProvider } from "@/lib/use-kinwhy-meals";
import "./globals.css";

const fontHead = IBM_Plex_Sans_Thai({
  subsets: ["thai", "latin"],
  weight: ["300", "400", "500", "600", "700"],
  variable: "--font-thai",
});

const fontBody = IBM_Plex_Sans_Thai_Looped({
  subsets: ["thai", "latin"],
  weight: ["400", "500", "600"],
  variable: "--font-thai-looped",
});

const THEME_INIT_SCRIPT = `(function(){try{var raw=localStorage.getItem('kinwhy:themeMode');var m=raw?JSON.parse(raw):'system';var d=m==='dark'||(m!=='light'&&window.matchMedia('(prefers-color-scheme: dark)').matches);var r=document.documentElement;r.classList.toggle('dark',d);r.style.colorScheme=d?'dark':'light';}catch(e){}})();`;

export const metadata: Metadata = {
  title: "KinWhy AI",
  applicationName: "KinWhy AI",
  description:
    "ประเมินสัดส่วนผัก ข้าว-แป้ง โปรตีน เทียบจานสุขภาพ 2:1:1 และงบดุลสะสมรายวัน พร้อมเชื่อมกล้องห้อยคอและโหมดผู้ดูแล",
  manifest: "/manifest.webmanifest",
  appleWebApp: {
    capable: true,
    title: "KinWhy AI",
    statusBarStyle: "default",
  },
  icons: {
    icon: [
      { url: "/favicon.ico", sizes: "any" },
      { url: "/icons/icon-192.png", sizes: "192x192", type: "image/png" },
      { url: "/icons/icon-512.png", sizes: "512x512", type: "image/png" },
    ],
    apple: "/icons/icon-180.png",
  },
};

export const viewport: Viewport = {
  width: "device-width",
  initialScale: 1,
  viewportFit: "cover",
  themeColor: [
    { media: "(prefers-color-scheme: light)", color: "#FFFFFF" },
    { media: "(prefers-color-scheme: dark)", color: "#000000" },
  ],
};

export default function RootLayout({
  children,
}: Readonly<{
  children: React.ReactNode;
}>) {
  return (
    <html lang="th" suppressHydrationWarning className={`${fontHead.variable} ${fontBody.variable}`}>
      <head>
        <script dangerouslySetInnerHTML={{ __html: THEME_INIT_SCRIPT }} />
      </head>
      <body className="min-h-dvh bg-background text-foreground antialiased">
        <ThemeProvider>
          <LanguageProvider>
            <AuthProvider>
              <KinWhyDataProvider>
                <MealCaptureProvider>
                  <CapacitorBridge />
                  <main className="mx-auto max-w-[480px] pb-32">{children}</main>
                  <AppDock />
                </MealCaptureProvider>
              </KinWhyDataProvider>
            </AuthProvider>
          </LanguageProvider>
        </ThemeProvider>
      </body>
    </html>
  );
}
