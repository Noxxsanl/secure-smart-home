"use client";

import { createContext, useContext } from "react";
import Link from "next/link";
import { useRouter } from "next/navigation";

// ---------------------------------------------------------------------------
// Tiền tố đường dẫn của "cổng" đang hiển thị. App web gộp 3 cổng vào một app Next:
// khách ở gốc ("" ), Admin dưới "/admin", Operator dưới "/operator". Module chỉ
// viết đường dẫn theo cổng ("/devices", "/smart-homes/3"); AppLink / useAppRouter
// tự thêm tiền tố nên cùng một module chạy được ở cả 3 cổng.
//
// Chuyển sang cổng khác luôn là tải lại trang đầy đủ (thẻ <a href> thường, không phải window.location),
// không dùng AppLink — mỗi cổng có AuthProvider và cache riêng.
// ---------------------------------------------------------------------------

const BasePathContext = createContext("");

/** `base` là "" hoặc "/admin", "/operator" (không có dấu "/" ở cuối). */
export function BasePathProvider({ base, children }: { base: string; children: React.ReactNode }) {
  return <BasePathContext.Provider value={base}>{children}</BasePathContext.Provider>;
}

export function useBasePath(): string {
  return useContext(BasePathContext);
}

/**
 * Thêm tiền tố `base` vào đường dẫn nội bộ (bắt đầu bằng "/", không phải "//").
 * Đường dẫn đã mang tiền tố thì giữ nguyên; URL ngoài / "#..." / "?..." không đổi. Base "" không đổi gì.
 */
export function withBase(base: string, href: string): string {
  if (!base || !href.startsWith("/") || href.startsWith("//")) return href;
  if (href === base || href.startsWith(`${base}/`) || href.startsWith(`${base}?`) || href.startsWith(`${base}#`)) return href;
  if (href === "/") return base;
  return `${base}${href}`;
}

/** Bỏ tiền tố `base` khỏi pathname ("/admin/devices" → "/devices"; "/admin" → "/"). */
export function stripBase(base: string, pathname: string): string {
  if (!base) return pathname;
  if (pathname === base) return "/";
  return pathname.startsWith(`${base}/`) ? pathname.slice(base.length) : pathname;
}

type LinkProps = React.ComponentProps<typeof Link>;

/** Thay cho `next/link` trong module: tự thêm tiền tố cổng cho href nội bộ. */
export function AppLink({ href, ...props }: LinkProps) {
  const base = useBasePath();
  const resolved =
    typeof href === "string"
      ? withBase(base, href)
      : { ...href, pathname: href.pathname ? withBase(base, href.pathname) : href.pathname };
  return <Link href={resolved} {...props} />;
}

type AppRouter = {
  push: (href: string) => void;
  replace: (href: string) => void;
  back: () => void;
  forward: () => void;
  refresh: () => void;
  prefetch: (href: string) => void;
};

/** Thay cho `useRouter` trong module: push/replace/prefetch tự thêm tiền tố cổng. */
export function useAppRouter(): AppRouter {
  const router = useRouter();
  const base = useBasePath();
  return {
    push: (href) => router.push(withBase(base, href)),
    replace: (href) => router.replace(withBase(base, href)),
    back: () => router.back(),
    forward: () => router.forward(),
    refresh: () => router.refresh(),
    prefetch: (href) => router.prefetch(withBase(base, href)),
  };
}
