import { redirect } from "next/navigation";
import { ADMIN } from "@/config/portals";

// Chưa đăng nhập thì proxy / AuthGuard của trang chủ sẽ chuyển tiếp về trang đăng nhập.
export default function Home() {
  redirect(ADMIN.homePath);
}
