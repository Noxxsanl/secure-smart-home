import type { Metadata } from "next";
import { AuthProvider } from "@shh/auth";
import { BasePathProvider } from "@shh/ui";
import { LOGIN_PATHS, ADMIN } from "@/config/portals";

export const metadata: Metadata = {
  title: ADMIN.name,
  description: "Cổng quản trị nền tảng Smart Home dành cho Admin.",
};

export default function AdminLayout({ children }: { children: React.ReactNode }) {
  return (
    <BasePathProvider base={ADMIN.basePath}>
      <AuthProvider portal={ADMIN} loginPaths={LOGIN_PATHS}>{children}</AuthProvider>
    </BasePathProvider>
  );
}
