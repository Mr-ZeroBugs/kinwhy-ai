import type { Metadata, Viewport } from "next";
import { IBM_Plex_Sans_Thai, IBM_Plex_Sans_Thai_Looped } from "next/font/google";
import { AuthProvider } from "@/components/auth-provider";
import { AppDock } from "@/components/app-dock";
import { MealCaptureProvider } from "@/components/meal-capture-context";
import "./globals.css";

const fontHead = IBM_Plex_Sans_Thai({
  subsets: ["thai", "latin"],
  weight: ["400", "500", "600", "700"],
  variable: "--font-thai",
});

const fontBody = IBM_Plex_Sans_Thai_Looped({
  subsets: ["thai", "latin"],
  weight: ["400", "500", "600"],
  variable: "--font-thai-looped",
});

export const metadata: Metadata = {
  title: "KinWhy AI · สมดุลจานอาหารไทย",
  description:
    "ประเมินสัดส่วนผัก ข้าว-แป้ง โปรตีน เทียบจานสุขภาพ 2:1:1 และงบดุลสะสมรายวัน พร้อมเชื่อมกล้องห้อยคอและโหมดผู้ดูแล",
  icons: {
    icon: "/icons/icon-192.png",
    apple: "/icons/icon-180.png",
  },
};

export const viewport: Viewport = {
  width: "device-width",
  initialScale: 1,
  viewportFit: "cover",
  themeColor: [
    { media: "(prefers-color-scheme: light)", color: "#F6F1E8" },
    { media: "(prefers-color-scheme: dark)", color: "#14120F" },
  ],
};

export default function RootLayout({
  children,
}: Readonly<{
  children: React.ReactNode;
}>) {
  return (
    <html lang="th" className={`${fontHead.variable} ${fontBody.variable}`}>
      <body className="min-h-dvh bg-background text-foreground antialiased">
        <AuthProvider>
          <MealCaptureProvider>
            <main className="pb-28">{children}</main>
            <AppDock />
          </MealCaptureProvider>
        </AuthProvider>
      </body>
    </html>
  );
}
