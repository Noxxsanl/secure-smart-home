import { redirect } from "next/navigation";
import { OPERATOR } from "@/config/portals";

// Chưa đăng nhập thì proxy / AuthGuard của trang chủ sẽ chuyển tiếp về trang đăng nhập.
export default function Home() {
  redirect(OPERATOR.homePath);
}
