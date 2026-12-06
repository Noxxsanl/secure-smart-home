import type { Metadata } from "next";
import "./globals.css";
import { ThemeProvider } from "@shh/ui";

// Layout gốc chỉ giữ khung HTML + theme. Mỗi cổng (customer / admin / operator) có layout riêng
// với AuthProvider, tiền tố đường dẫn và metadata của cổng đó.
export const metadata: Metadata = {
  title: "Smart Home",
  description: "Nền tảng Smart Home: cổng khách hàng, Admin và Operator.",
};

export default function RootLayout({
  children,
}: Readonly<{
  children: React.ReactNode;
}>) {
  return (
    // suppressHydrationWarning bắt buộc vì next-themes ghi attribute `class` lên <html>
    // sau khi hydration để áp dụng theme đã lưu, nếu không React sẽ báo lỗi hydration mismatch.
    <html lang="vi" className="h-full antialiased" suppressHydrationWarning>
      <body className="min-h-screen bg-[#F6F8FB] dark:bg-slate-900 text-gray-900 dark:text-slate-100">
        <ThemeProvider>{children}</ThemeProvider>
      </body>
    </html>
  );
}
