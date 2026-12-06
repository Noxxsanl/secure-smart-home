import type { Metadata } from "next";
import { AuthProvider } from "@shh/auth";
import { BasePathProvider } from "@shh/ui";
import { LOGIN_PATHS, CUSTOMER } from "@/config/portals";

export const metadata: Metadata = {
  title: CUSTOMER.name,
  description: "Cổng web cho khách hàng: điều khiển và quản lý Smart Home của bạn.",
};

export default function CustomerLayout({ children }: { children: React.ReactNode }) {
  return (
    <BasePathProvider base={CUSTOMER.basePath}>
      <AuthProvider portal={CUSTOMER} loginPaths={LOGIN_PATHS}>{children}</AuthProvider>
    </BasePathProvider>
  );
}
