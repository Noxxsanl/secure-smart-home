import type { Metadata } from "next";
import { AuthProvider } from "@shh/auth";
import { BasePathProvider } from "@shh/ui";
import { LOGIN_PATHS, OPERATOR } from "@/config/portals";

export const metadata: Metadata = {
  title: OPERATOR.name,
  description: "Cổng vận hành Smart Home dành cho Operator.",
};

export default function OperatorLayout({ children }: { children: React.ReactNode }) {
  return (
    <BasePathProvider base={OPERATOR.basePath}>
      <AuthProvider portal={OPERATOR} loginPaths={LOGIN_PATHS}>{children}</AuthProvider>
    </BasePathProvider>
  );
}
