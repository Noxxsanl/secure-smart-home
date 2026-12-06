"use client";

import { NotFoundView } from "@shh/ui";
import { useHomePath } from "@/widgets/useHomePath";

// Nằm ngoài layout của từng cổng nên chọn "Về trang chủ" theo tiền tố của URL đang xem.
export default function NotFoundPage() {
  return <NotFoundView homeHref={useHomePath()} />;
}
