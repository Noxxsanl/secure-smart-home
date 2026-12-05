// Tập nhà của một connection (lọc sự kiện THEO TỪNG CONNECTION: chỉ nhà mà user là thành viên; mọi thành viên
// thấy mọi thiết bị của nhà nên không còn phạm vi theo thiết bị).
import { listEffectiveHomeIds } from "../../homes";
import type { Connection } from "./ws-connection";

/** Nạp lại tập nhà của user (sau khi thêm/xoá thành viên…). */
export async function loadHomes(userId: number): Promise<Set<number>> {
  return new Set(await listEffectiveHomeIds(userId));
}

export function refreshHomes(conn: Connection): Promise<void> {
  if (conn.userId === null) return Promise.resolve();
  // Gộp các lần refresh chồng nhau (nhiều home_changed liên tiếp) thành một
  if (conn.refreshing) return conn.refreshing;
  const userId = conn.userId;
  conn.refreshing = loadHomes(userId)
    .then((homes) => {
      conn.homes = homes;
    })
    .catch((err: unknown) => {
      console.error("[wsHub] refresh homes failed:", err instanceof Error ? err.message : "unknown error");
    })
    .finally(() => {
      conn.refreshing = null;
    });
  return conn.refreshing;
}
