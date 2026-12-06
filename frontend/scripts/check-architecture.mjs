// Kiểm quy tắc phụ thuộc của frontend (chỉ dùng `typescript` đã có sẵn, không cài thêm công cụ).
// Chạy: npm run check:arch   (tuỳ chọn: --package <tên> chỉ báo lỗi của package đó, VD --package devices)
//
// Quy tắc (giải thích ở README.md §Quy tắc phụ thuộc):
//   R1  App (apps/*, hiện chỉ còn apps/web) chỉ import package qua cửa ra công khai, không import
//       @shh/api-client hay swr (app không gọi API trực tiếp) và không import file của app khác.
//   R2  Trong module: features/<x> dùng api/, model/, ui/ của chính module; api/ → api/, model/;
//       ui/ → ui/, model/ (ui không gọi API); model/ → model/.
//   R3  features/<a> không import features/<b>, kể cả cùng module — ghép ở trang của app.
//   R4  Module không import module khác, trừ @shh/auth (người dùng hiện tại, nhà đang chọn, role-gate).
//   R5  @shh/ui không import modules/; @shh/api-client chỉ dùng @shh/utils; @shh/utils không dùng @shh/*.
//   R6  Import package khác chỉ qua cửa ra khai báo trong "exports" (không đi sâu vào src/), và
//       import tương đối không được thoát ra ngoài package.
//   R7  Module (packages/modules/**, trừ @shh/auth) không tự điều hướng bằng API của Next/trình duyệt: app web
//       gộp 3 cổng dưới các tiền tố đường dẫn (/, /admin, /operator), nên module dùng AppLink / useAppRouter
//       của @shh/ui (tự thêm tiền tố cổng). Cụ thể, trong module cấm:
//         - import `next/link` (và `next/link/...`), mọi `next/router`, mọi spec bắt đầu `next/dist/`;
//         - từ `next/navigation`: import `useRouter` / `redirect` / `permanentRedirect`, import dạng namespace
//           hoặc default (`import * as nav`), `import("next/navigation")` động;
//         - re-export từ `next/navigation` / `next/router` / `next/link` (`export … from`, `export * from`);
//         - dùng `window.location` / `document.location` / `globalThis.location` / `self.location` (hoặc `location.*`
//           trần) để điều hướng; chỉ được ĐỌC `.pathname .search .hash .origin .host .hostname .protocol`
//           (không gán) — VD `window.location.assign(...)`, `window.location.href = ...` đều bị chặn.
//       Vẫn dùng trực tiếp được: usePathname, useSearchParams, useParams, notFound. Chuyển sang cổng khác
//       (cần tải lại trang) viết bằng thẻ <a href> chứ không dùng window.location.
import { createRequire } from "node:module";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const FRONTEND = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const require = createRequire(path.join(FRONTEND, "package.json"));
const ts = require("typescript");

const args = process.argv.slice(2);
const onlyPackage = args.includes("--package") ? args[args.indexOf("--package") + 1] : null;

const norm = (p) => p.split(path.sep).join("/");
const readJson = (f) => JSON.parse(fs.readFileSync(f, "utf8"));

// --- Danh sách package ------------------------------------------------------
const packages = []; // { name, kind: app|module|ui|utils|api-client|config, dir, exports: Set }
for (const app of fs.readdirSync(path.join(FRONTEND, "apps"))) {
  const dir = `apps/${app}`;
  if (fs.existsSync(path.join(FRONTEND, dir, "package.json"))) packages.push({ name: readJson(path.join(FRONTEND, dir, "package.json")).name, kind: "app", dir, short: app });
}
for (const base of ["packages", "packages/modules"]) {
  for (const entry of fs.readdirSync(path.join(FRONTEND, base))) {
    const dir = `${base}/${entry}`;
    const pkgFile = path.join(FRONTEND, dir, "package.json");
    if (!fs.existsSync(pkgFile)) continue;
    const pkg = readJson(pkgFile);
    const kind = base === "packages/modules" ? "module" : entry;
    packages.push({ name: pkg.name, kind, dir, short: entry, exports: new Set(Object.keys(pkg.exports ?? {})) });
  }
}
const byName = new Map(packages.map((p) => [p.name, p]));
const packageOfFile = (rel) =>
  packages.filter((p) => rel.startsWith(`${p.dir}/`)).sort((a, b) => b.dir.length - a.dir.length)[0] ?? null;

// --- File nguồn -------------------------------------------------------------
const files = [];
(function walk(dir) {
  for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
    if (["node_modules", ".next", "public"].includes(e.name)) continue;
    const full = path.join(dir, e.name);
    if (e.isDirectory()) walk(full);
    else if (/\.(ts|tsx)$/.test(e.name) && !e.name.endsWith(".d.ts")) files.push(norm(path.relative(FRONTEND, full)));
  }
})(FRONTEND);

/** Vị trí của file trong module: { layer: features|api|model|ui|root, feature } */
function placeInModule(pkg, rel) {
  const parts = rel.slice(pkg.dir.length + 1).split("/"); // src/<layer>/...
  if (parts[0] !== "src") return { layer: "other" };
  if (parts.length === 2) return { layer: "root" };
  if (parts[1] === "features") return { layer: "features", feature: parts[2] };
  return { layer: parts[1] };
}

const LAYER_ALLOWED = {
  features: ["api", "model", "ui"],
  api: ["api", "model"],
  ui: ["ui", "model"],
  model: ["model"],
};

// Phần đọc được của `window.location` mà module được dùng (R7) — mọi thứ khác (href, assign, replace, gán…) bị chặn.
const LOCATION_READ_PROPS = new Set(["pathname", "search", "hash", "origin", "host", "hostname", "protocol"]);
const LOCATION_OWNERS = new Set(["window", "document", "globalThis", "self"]);

// Trả về { imports, locations }.
//  imports   — { spec, line, names, ns, exp }: `names` là các tên import có tên (VD useRouter); `ns` = import
//              namespace/default hoặc import() động (không biết lấy tên gì); `exp` = `export … from`.
//              Import/export chỉ-kiểu (`import type`, `export type`) không có hiệu lực lúc chạy nên bỏ qua cờ ns/exp/names.
//  locations — { line, text } các chỗ dùng `window.location` không thuộc dạng chỉ-đọc (R7).
function parseFile(rel) {
  const text = fs.readFileSync(path.join(FRONTEND, rel), "utf8");
  const sf = ts.createSourceFile(rel, text, ts.ScriptTarget.Latest, true, rel.endsWith("x") ? ts.ScriptKind.TSX : ts.ScriptKind.TS);
  const imports = [];
  const locations = [];
  const lineOf = (node) => sf.getLineAndCharacterOfPosition(node.getStart(sf)).line + 1;
  const isAssignTarget = (node) => {
    const p = node.parent;
    return (
      (ts.isBinaryExpression(p) && p.left === node && p.operatorToken.kind >= ts.SyntaxKind.FirstAssignment && p.operatorToken.kind <= ts.SyntaxKind.LastAssignment) ||
      ((ts.isPrefixUnaryExpression(p) || ts.isPostfixUnaryExpression(p)) && (p.operator === ts.SyntaxKind.PlusPlusToken || p.operator === ts.SyntaxKind.MinusMinusToken))
    );
  };
  // `loc` là biểu thức trỏ tới đối tượng location: chỉ cho phép đọc `.pathname`… (không gán).
  const checkLocation = (loc) => {
    const p = loc.parent;
    if (ts.isPropertyAccessExpression(p) && p.expression === loc && LOCATION_READ_PROPS.has(p.name.text) && !isAssignTarget(p)) return;
    locations.push({ line: lineOf(loc), text: loc.getText(sf).slice(0, 40) });
  };
  const visit = (node) => {
    if ((ts.isImportDeclaration(node) || ts.isExportDeclaration(node)) && node.moduleSpecifier && ts.isStringLiteral(node.moduleSpecifier)) {
      const isImport = ts.isImportDeclaration(node);
      const clause = isImport ? node.importClause : undefined;
      const typeOnly = isImport ? !!clause?.isTypeOnly : node.isTypeOnly;
      const bindings = clause?.namedBindings;
      const names = !typeOnly && bindings && ts.isNamedImports(bindings)
        ? bindings.elements.filter((e) => !e.isTypeOnly).map((e) => (e.propertyName ?? e.name).text)
        : [];
      const ns = isImport && !typeOnly && !!clause && (!!clause.name || (!!bindings && ts.isNamespaceImport(bindings)));
      imports.push({ spec: node.moduleSpecifier.text, line: lineOf(node), names, ns, exp: !isImport && !typeOnly });
    } else if (ts.isCallExpression(node) && node.expression.kind === ts.SyntaxKind.ImportKeyword && ts.isStringLiteral(node.arguments[0])) {
      imports.push({ spec: node.arguments[0].text, line: lineOf(node), names: [], ns: true, exp: false });
    } else if (ts.isPropertyAccessExpression(node) && node.name.text === "location" && ts.isIdentifier(node.expression) && LOCATION_OWNERS.has(node.expression.text)) {
      checkLocation(node);
    } else if (ts.isIdentifier(node) && node.text === "location" && ts.isPropertyAccessExpression(node.parent) && node.parent.expression === node) {
      // `location.href = …` / `location.assign(…)` viết trần (bỏ qua nếu là phần `.location` của biểu thức khác — đã xử lý ở nhánh trên).
      checkLocation(node);
    }
    ts.forEachChild(node, visit);
  };
  visit(sf);
  return { imports, locations };
}

const violations = [];
const report = (rule, rel, line, msg) => violations.push({ rule, where: `${rel}:${line}`, msg, pkg: packageOfFile(rel) });

for (const rel of files) {
  const pkg = packageOfFile(rel);
  if (!pkg || rel.startsWith("scripts/")) continue;
  const place = pkg.kind === "module" ? placeInModule(pkg, rel) : null;

  const { imports, locations } = parseFile(rel);
  const r7 = pkg.kind === "module" && pkg.name !== "@shh/auth";
  // R7 (điều hướng bằng window.location): chỉ được đọc pathname/search/hash/origin/host/hostname/protocol.
  if (r7) {
    for (const { line, text } of locations) {
      report("R7", rel, line, `module không điều hướng/gán bằng \`${text}\` — dùng AppLink / useAppRouter của @shh/ui (chuyển cổng: thẻ <a href>); chỉ được đọc pathname, search, hash, origin, host, hostname, protocol`);
    }
  }

  for (const { spec, line, names, ns, exp } of imports) {
    // R7: module (trừ auth) đi qua AppLink / useAppRouter của @shh/ui thay vì API điều hướng của Next.
    if (r7) {
      const AppRouterHint = "dùng AppLink / useAppRouter của @shh/ui (tự thêm tiền tố cổng)";
      if (spec === "next/link" || spec.startsWith("next/link/")) report("R7", rel, line, `module không import next/link — dùng AppLink của @shh/ui (tự thêm tiền tố cổng)`);
      if (spec === "next/router" || spec.startsWith("next/router/")) report("R7", rel, line, `module không import next/router — ${AppRouterHint}`);
      if (spec.startsWith("next/dist/")) report("R7", rel, line, `module không import nội bộ Next ("${spec}") — ${AppRouterHint}`);
      if (spec === "next/navigation") {
        if (names.includes("useRouter")) report("R7", rel, line, `module không import useRouter — dùng useAppRouter của @shh/ui (tự thêm tiền tố cổng)`);
        for (const fn of ["redirect", "permanentRedirect"]) {
          if (names.includes(fn)) report("R7", rel, line, `module không import ${fn} từ next/navigation (đường dẫn thiếu tiền tố cổng) — dùng useAppRouter().replace của @shh/ui`);
        }
        if (ns) report("R7", rel, line, `module không import namespace/default/động của next/navigation — import có tên (usePathname, useSearchParams, useParams, notFound)`);
      }
      if (exp && spec === "next/navigation") {
        report("R7", rel, line, `module không re-export từ ${spec} — ${AppRouterHint}`);
      }
    }
    // Import tương đối hoặc alias @/ của app → file trong chính package.
    if (spec.startsWith(".") || spec.startsWith("@/")) {
      if (spec.endsWith(".css")) continue;
      const target = spec.startsWith("@/") ? `${pkg.dir}/src/${spec.slice(2)}` : norm(path.join(path.dirname(rel), spec));
      if (spec.startsWith("@/") && pkg.kind !== "app") report("R6", rel, line, `alias "@/" chỉ dùng trong app — dùng đường dẫn tương đối`);
      if (!target.startsWith(`${pkg.dir}/`)) {
        report("R6", rel, line, `import tương đối "${spec}" thoát ra ngoài ${pkg.name}`);
        continue;
      }
      if (pkg.kind !== "module" || !place) continue;
      const tPlace = placeInModule(pkg, target);
      if (place.layer === "root" || tPlace.layer === "other") continue;
      if (tPlace.layer === "root") {
        report("R2", rel, line, `không import index.ts của chính module ("${spec}") — import thẳng file cần dùng`);
        continue;
      }
      if (place.layer === "features") {
        if (tPlace.layer === "features" && tPlace.feature !== place.feature) {
          report("R3", rel, line, `features/${place.feature} import features/${tPlace.feature} — ghép ở trang của app`);
        }
        continue;
      }
      const allowed = LAYER_ALLOWED[place.layer] ?? [];
      if (!allowed.includes(tPlace.layer)) report("R2", rel, line, `${place.layer}/ không được import ${tPlace.layer}/ ("${spec}")`);
      continue;
    }

    // Package của workspace.
    const m = spec.match(/^(@shh\/[a-z-]+)(\/.*)?$/);
    if (m) {
      const target = byName.get(m[1]);
      if (!target) {
        report("R6", rel, line, `package không tồn tại: ${m[1]}`);
        continue;
      }
      const sub = m[2] ? `.${m[2]}` : ".";
      if (target.exports && !target.exports.has(sub)) report("R6", rel, line, `"${spec}" không phải cửa ra công khai của ${target.name}`);
      if (target === pkg) {
        report("R6", rel, line, `tự import chính package qua tên "${spec}" — dùng đường dẫn tương đối`);
        continue;
      }
      if (pkg.kind === "app") {
        if (target.kind === "api-client") report("R1", rel, line, `app không gọi API trực tiếp — dùng hook/feature của module thay vì ${spec}`);
      } else if (pkg.kind === "module") {
        if (target.kind === "module" && target.name !== "@shh/auth") report("R4", rel, line, `module ${pkg.short} import module ${target.short} — ghép ở trang của app`);
      } else if (pkg.kind === "ui") {
        if (target.kind === "module") report("R5", rel, line, `@shh/ui không import modules/ (${spec})`);
      } else if (pkg.kind === "api-client") {
        if (target.kind !== "utils") report("R5", rel, line, `@shh/api-client chỉ được dùng @shh/utils (${spec})`);
      } else if (pkg.kind === "utils") {
        report("R5", rel, line, `@shh/utils không phụ thuộc package nào của workspace (${spec})`);
      }
      continue;
    }
    if (spec.startsWith("@smarthome/")) report("R6", rel, line, `package cũ "${spec}" đã bỏ — dùng @shh/*`);
    if (pkg.kind === "app" && (spec === "swr" || spec.startsWith("swr/"))) report("R1", rel, line, `app không gọi API trực tiếp (${spec}) — dùng hook của module`);
  }
}

const shown = onlyPackage ? violations.filter((v) => v.pkg?.short === onlyPackage) : violations;
if (shown.length === 0) {
  console.log(`check:arch OK — ${files.length} file, ${packages.length} package.`);
  process.exit(0);
}
for (const v of shown.sort((a, b) => a.where.localeCompare(b.where))) console.log(`${v.rule}  ${v.where}  ${v.msg}`);
console.log(`\n${shown.length} vi phạm.`);
process.exit(1);
