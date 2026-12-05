"use client";

import { useState } from "react";
import { useRouter } from "next/navigation";
import { LogOut, Mail, Trash2, Users } from "lucide-react";
import { ConfirmDialog, EmptyState, Skeleton, useToast, ErrorPanel } from "@shh/ui";
import {
  errorStatus, exactly, useRevalidate, homesKey, overviewKey, notificationsPrefix, portalErrorMessage,
} from "@shh/api-client/portal";
import { inviteMember, leaveHome, membersKey, removeMember, useMembers } from "../../api/members.api";
import type { InviteMemberInput, MyHome, PortalMember } from "@shh/api-client/portal";
import { formatDate } from "@shh/utils";
import { MEMBER_ROLE_LABELS, permissionsFor, ROLE_HINTS, HomeGate, useCurrentHome } from "@shh/auth";
import InviteMemberForm from "./InviteMemberForm";

// Thông điệp riêng cho các lỗi của luồng mời / xoá thành viên.
const MEMBER_ERRORS: Record<string, string> = {
  INVALID_INPUT: "Thông tin chưa hợp lệ. Kiểm tra lại tên và email người được mời (VD: ten@example.com).",
  FORBIDDEN: "Chỉ chủ nhà (Owner) mới quản lý được thành viên.",
  NOT_FOUND: "Thành viên hoặc lời mời này không còn tồn tại. Danh sách sẽ được làm mới.",
};

// OWNER trước, thành viên đang hoạt động, rồi lời mời đang chờ.
function rank(m: PortalMember): number {
  if (m.role === "OWNER") return 0;
  return m.pending ? 2 : 1;
}

function memberSubtitle(m: PortalMember): React.ReactNode {
  if (m.pending) {
    return (
      <span className="inline-flex items-center gap-1">
        <Mail className="h-3 w-3" /> Chờ chấp nhận · lời mời hết hạn {formatDate(m.invite_expires_at)}
      </span>
    );
  }
  return ROLE_HINTS[m.role];
}

type MembersPageProps = {
  /** Lời mời đang chờ của chính tôi — app ghép `MyInvitations` (cùng module, feature riêng). */
  invitationsSlot?: React.ReactNode;
};

function Members({ myHome, invitationsSlot }: { myHome: MyHome } & MembersPageProps) {
  const router = useRouter();
  const { refresh } = useCurrentHome();
  const { showToast } = useToast();
  const revalidate = useRevalidate();
  const homeId = myHome.home.id;
  const perms = permissionsFor(myHome.role);
  const { data: members, error, mutate } = useMembers(homeId);
  const [toRemove, setToRemove] = useState<PortalMember | null>(null);
  const [confirmLeave, setConfirmLeave] = useState(false);

  /** Chạy một thao tác ghi rồi làm mới danh sách; trả về thông điệp lỗi hoặc null khi thành công. */
  async function run(action: () => Promise<unknown>, success: string): Promise<string | null> {
    try {
      await action();
      await revalidate(membersKey(homeId), overviewKey(homeId), exactly(homesKey), notificationsPrefix);
      showToast(success);
      return null;
    } catch (err) {
      // 404 / 409 thường do danh sách đã cũ (lời mời hết hạn, người đó đã rời nhà) — tải lại cho khớp.
      const status = errorStatus(err);
      if (status === 404 || status === 409) void mutate();
      return portalErrorMessage(err, MEMBER_ERRORS);
    }
  }

  const invite = (input: InviteMemberInput) =>
    run(() => inviteMember(homeId, input), `Đã gửi lời mời tới ${input.email}. Lời mời có hiệu lực 7 ngày.`);

  async function remove(member: PortalMember) {
    const failure = await run(
      () => removeMember(member.id),
      member.pending ? `Đã huỷ lời mời gửi tới ${member.name}.` : `Đã xoá ${member.name} khỏi nhà.`,
    );
    if (failure) showToast(failure, false);
  }

  async function leave() {
    try {
      await leaveHome(homeId);
    } catch (err) {
      showToast(portalErrorMessage(err), false); // VD OWNER_CANNOT_LEAVE
      return;
    }
    showToast("Bạn đã rời khỏi nhà.");
    // Tải lại danh sách nhà: nhà vừa rời biến mất, "nhà đang chọn" tự chuyển sang nhà khác (hoặc màn hình chưa có nhà).
    await refresh();
    router.push("/home");
  }

  const sorted = [...(members ?? [])].sort((a, b) => rank(a) - rank(b));

  return (
    <div className="w-full space-y-4">
      {invitationsSlot}

      <div className="flex flex-wrap items-end justify-between gap-3">
        <div>
          <h1 className="text-lg font-semibold text-gray-900 dark:text-slate-100">Thành viên</h1>
          <p className="mt-0.5 text-sm text-gray-500 dark:text-slate-400">
            {perms.canManageMembers
              ? "Bạn là chủ nhà — có thể mời hoặc xoá thành viên."
              : `Bạn là ${MEMBER_ROLE_LABELS[myHome.role].toLowerCase()} của ${myHome.home.name}. Chỉ chủ nhà mới quản lý được thành viên.`}
          </p>
        </div>
        {perms.canLeave && (
          <button
            type="button" onClick={() => setConfirmLeave(true)}
            className="inline-flex items-center gap-1.5 rounded border border-critical/40 px-3.5 py-1.5 text-sm font-semibold text-critical transition hover:bg-critical-soft"
          >
            <LogOut className="h-4 w-4" /> Rời khỏi nhà
          </button>
        )}
      </div>

      {perms.canManageMembers && <InviteMemberForm onInvite={invite} />}

      <div className="overflow-hidden rounded-md border border-[#E5EAF0] dark:border-slate-700 bg-white dark:bg-slate-800">
        {!members ? (
          error ? (
            <div className="p-4"><ErrorPanel error={error} onRetry={() => mutate()} /></div>
          ) : (
            <div className="space-y-2 p-4"><Skeleton className="h-10" /><Skeleton className="h-10" /></div>
          )
        ) : sorted.length === 0 ? (
          <EmptyState icon={Users} title="Chưa có thành viên" />
        ) : (
          <ul className="divide-y divide-gray-100 dark:divide-slate-700">
            {sorted.map((m) => (
              <li key={m.id} className="flex flex-wrap items-center gap-3 px-4 py-3">
                <div className="flex h-9 w-9 shrink-0 items-center justify-center rounded-full bg-brand-soft text-xs font-bold text-brand">
                  {m.initials}
                </div>
                <div className="min-w-48 flex-1">
                  <p className="text-sm font-semibold text-gray-900 dark:text-slate-100">
                    {m.name}
                    {m.is_me && <span className="ml-1.5 text-xs font-medium text-gray-400">(Bạn)</span>}
                  </p>
                  {m.email && <p className="text-xs text-gray-500 dark:text-slate-400">{m.email}</p>}
                  <p className="text-xs text-gray-400 dark:text-slate-500">{memberSubtitle(m)}</p>
                </div>

                <span className="rounded bg-gray-100 dark:bg-slate-700 px-2 py-0.5 text-[11px] font-semibold text-gray-600 dark:text-slate-300">
                  {MEMBER_ROLE_LABELS[m.role]}
                </span>

                {perms.canManageMembers && m.role !== "OWNER" && (
                  <div className="flex gap-1">
                    <button
                      type="button" onClick={() => setToRemove(m)}
                      aria-label={m.pending ? `Huỷ lời mời gửi tới ${m.name}` : `Xoá ${m.name} khỏi nhà`}
                      title={m.pending ? "Huỷ lời mời" : "Xoá khỏi nhà"}
                      className="rounded p-1.5 text-gray-400 transition hover:bg-critical-soft hover:text-critical"
                    >
                      <Trash2 className="h-4 w-4" />
                    </button>
                  </div>
                )}
              </li>
            ))}
          </ul>
        )}
      </div>

      <ConfirmDialog
        open={!!toRemove}
        title={toRemove?.pending ? "Huỷ lời mời" : "Xoá thành viên"}
        description={
          toRemove?.pending
            ? `Lời mời gửi tới ${toRemove.name} sẽ bị huỷ — họ không thể tham gia bằng lời mời này nữa.`
            : `${toRemove?.name ?? ""} sẽ mất quyền truy cập nhà này ngay lập tức.`
        }
        confirmLabel={toRemove?.pending ? "Huỷ lời mời" : "Xoá"}
        cancelLabel="Giữ lại"
        danger
        onConfirm={() => {
          const member = toRemove;
          setToRemove(null);
          if (member) void remove(member);
        }}
        onCancel={() => setToRemove(null)}
      />

      <ConfirmDialog
        open={confirmLeave}
        title="Rời khỏi nhà"
        description={`Bạn sẽ không còn xem hay điều khiển được ${myHome.home.name}. Muốn quay lại cần chủ nhà mời lại.`}
        confirmLabel="Rời khỏi nhà"
        cancelLabel="Ở lại"
        danger
        onConfirm={() => {
          setConfirmLeave(false);
          void leave();
        }}
        onCancel={() => setConfirmLeave(false)}
      />
    </div>
  );
}

export default function MembersPage({ invitationsSlot }: MembersPageProps) {
  return <HomeGate>{(home) => <Members myHome={home} invitationsSlot={invitationsSlot} />}</HomeGate>;
}
