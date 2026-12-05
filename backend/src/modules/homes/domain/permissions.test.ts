// Khoá ma trận quyền 2 vai trò (OWNER, MEMBER) và các hàm kiểm tra thuần. Không cần DB.
import assert from "node:assert/strict";
import { describe, it } from "node:test";
import { HttpError } from "../../../shared/errors/http-error";
import { MEMBER_ROLES, type MemberRole } from "../../../shared/types/domain";
import type { Permission } from "./access.types";
import { parseInviteRole } from "./invite-role";
import { ROLE_LABEL } from "./member.types";
import { ROLE_PERMISSIONS, assertPermission, canControlDevice, canEditRule, hasPermission, roleHasPermission } from "./permissions";

const ALL_PERMISSIONS: readonly Permission[] = [
  "view",
  "control_device",
  "rename",
  "view_automation",
  "create_automation",
  "manage_any_rule",
  "manage_members",
  "leave",
];

// Bảng hợp đồng: quyền nào của vai trò nào (đúng 2 cột OWNER | MEMBER)
const EXPECTED: Record<MemberRole, readonly Permission[]> = {
  OWNER: ["view", "control_device", "rename", "view_automation", "create_automation", "manage_any_rule", "manage_members"],
  MEMBER: ["view", "control_device", "rename", "view_automation", "create_automation", "leave"],
};

function accessOf(role: MemberRole): { permissions: readonly Permission[] } {
  return { permissions: ROLE_PERMISSIONS[role] };
}

describe("vai trò trong nhà", () => {
  it("chỉ còn OWNER và MEMBER", () => {
    assert.deepEqual([...MEMBER_ROLES], ["OWNER", "MEMBER"]);
    assert.deepEqual(Object.keys(ROLE_PERMISSIONS).sort(), ["MEMBER", "OWNER"]);
    assert.deepEqual(Object.keys(ROLE_LABEL).sort(), ["MEMBER", "OWNER"]);
    assert.equal(ROLE_LABEL.OWNER, "Chủ nhà");
    assert.equal(ROLE_LABEL.MEMBER, "Thành viên");
  });
});

describe("ma trận quyền", () => {
  for (const role of MEMBER_ROLES) {
    for (const permission of ALL_PERMISSIONS) {
      const expected = EXPECTED[role].includes(permission);
      it(`${role} ${expected ? "có" : "không có"} ${permission}`, () => {
        assert.equal(roleHasPermission(role, permission), expected);
        assert.equal(hasPermission(accessOf(role), permission), expected);
      });
    }
  }

  it("MEMBER không quản lý thành viên / rule người khác nhưng điều khiển được và rời nhà được", () => {
    assert.equal(roleHasPermission("MEMBER", "manage_members"), false);
    assert.equal(roleHasPermission("MEMBER", "manage_any_rule"), false);
    assert.equal(roleHasPermission("MEMBER", "control_device"), true);
    assert.equal(roleHasPermission("MEMBER", "leave"), true);
  });

  it("OWNER không có leave (OWNER_CANNOT_LEAVE)", () => {
    assert.equal(roleHasPermission("OWNER", "leave"), false);
    assert.equal(roleHasPermission("OWNER", "manage_members"), true);
  });

  it("assertPermission: thiếu quyền → 403, đủ quyền → không ném", () => {
    assert.doesNotThrow(() => assertPermission(accessOf("OWNER"), "manage_members"));
    assert.throws(
      () => assertPermission(accessOf("MEMBER"), "manage_members"),
      (err: unknown) => err instanceof HttpError && err.status === 403
    );
  });
});

describe("canEditRule", () => {
  it("OWNER sửa mọi rule, kể cả rule của người khác hoặc không rõ người tạo", () => {
    assert.equal(canEditRule(accessOf("OWNER"), 7, 1), true);
    assert.equal(canEditRule(accessOf("OWNER"), null, 1), true);
    assert.equal(canEditRule(accessOf("OWNER"), 1, 1), true);
  });

  it("MEMBER chỉ sửa rule do chính mình tạo", () => {
    assert.equal(canEditRule(accessOf("MEMBER"), 5, 5), true);
    assert.equal(canEditRule(accessOf("MEMBER"), 7, 5), false);
  });

  it("MEMBER không sửa rule không rõ người tạo (created_by null)", () => {
    assert.equal(canEditRule(accessOf("MEMBER"), null, 5), false);
  });
});

describe("canControlDevice", () => {
  it("relay: OWNER và MEMBER đều điều khiển được", () => {
    assert.equal(canControlDevice(accessOf("OWNER"), { category: "relay" }), true);
    assert.equal(canControlDevice(accessOf("MEMBER"), { category: "relay" }), true);
  });

  it("cảm biến, camera, cảm biến cửa, gateway: không điều khiển được", () => {
    for (const category of ["sensor", "camera", "door_contact", "gateway"] as const) {
      assert.equal(canControlDevice(accessOf("OWNER"), { category }), false, category);
      assert.equal(canControlDevice(accessOf("MEMBER"), { category }), false, category);
    }
  });

  it("vai trò không có control_device thì không điều khiển relay", () => {
    assert.equal(canControlDevice({ permissions: ["view"] }, { category: "relay" }), false);
  });
});

describe("parseInviteRole (trường role của lời mời)", () => {
  it("không gửi role hoặc gửi MEMBER → MEMBER", () => {
    assert.equal(parseInviteRole(undefined), "MEMBER");
    assert.equal(parseInviteRole("MEMBER"), "MEMBER");
  });

  it("role cũ hoặc OWNER → 400 INVALID_INPUT (không âm thầm thành MEMBER)", () => {
    for (const bad of ["GUEST", "CONTROLLER", "VIEWER", "OWNER", "member", "", null, 1, {}]) {
      assert.throws(
        () => parseInviteRole(bad),
        (err: unknown) => err instanceof HttpError && err.status === 400 && err.code === "INVALID_INPUT",
        String(bad)
      );
    }
  });
});
