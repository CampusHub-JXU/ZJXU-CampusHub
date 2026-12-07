# 学生学业情况查询（xsxyqk）抓包记录

- 抓取时间：2026-10-02（北京时间 00:12 前后）
- 抓取方式：Android 模拟器 `emulator-5554` 中 `edu.zjxu.jxucampushub.dev`（debug 包）的教务 H5 WebView → `adb forward tcp:9333 localabstract:webview_devtools_remote_<pid>` → Chrome DevTools Protocol（Network + Runtime 域）。在 CDP 里 `Page.reload` 一次，记录 Document/XHR 及其响应体；DOM 结构取自 reload 后渲染完成的页面。
- 访问路径：WebVPN（`webvpn.zjxu.edu.cn`）。直连 `jwzx.zjxu.edu.cn` 路径相同，只是去掉 WebVPN 前缀（见 §1），**直连形态本次未实测**。
- 脱敏：学号/`xh_id`/`su` → `<XH>`，姓名 → `<NAME>`；Cookie、`csrftoken` 已删；没有保存 HAR。课程/成绩样例只保留字段名、类型和格式，数值仅作示意。

---

## 1. 页面入口

| 项 | 值 |
|---|---|
| 菜单 | 信息查询 → 学生学业情况查询 |
| gnmkdm | `N105515` |
| 直连 URL | `https://jwzx.zjxu.edu.cn/jwglxt/xsxy/xsxyqk_cxXsxyqkIndex.html?gnmkdm=N105515&layout=default&su=<XH>` |
| WebVPN URL | `https://webvpn.zjxu.edu.cn/https/77726476706e69737468656265737421fae05b84692a62486b468ca88d1b203b/jwglxt/xsxy/xsxyqk_cxXsxyqkIndex.html?gnmkdm=N105515&layout=default&su=<XH>` |
| 方法 | GET，`text/html`，约 300 KB |
| 页面标题 | `学生学业情况查询` |
| 页面控制 JS | `/jwglxt/js/comp/jwglxt/xjgl/xyqk/cxXsxyqkIndex.js` |
| `_path` | `/jwglxt` |

WebVPN 形态下 XHR 的 URL 会被 wengine 改写，例如：
`.../jwglxt/xsxy/xsxyqk_cxJxzxjhxfyqKcxx.html?vpn-12-o2-jwzx.zjxu.edu.cn&gnmkdm=N105515&su=<XH>`。
其中 `gnmkdm`、`su` 是正方框架自动附加在 AJAX URL 上的 query。另外有两次 `GET /wengine-vpn/cookie?method=get&host=jwzx.zjxu.edu.cn&scheme=https&path=...`（wengine 自身的 cookie 同步，与业务无关）。

### 首屏隐藏 input（会作为 XHR 参数回传）

| id / name | 样例 | 说明 |
|---|---|---|
| `csrftoken` | （已删） | 正方 CSRF，本页 XHR **没有**回传它 |
| `sessionUserKey` | `<XH>` | |
| `gnmkdmKey` | `N105515` | |
| `xh_id` | `<XH>` | XHR 里已被注释掉，**不传** |
| `xxdm` | `10354` | 学校代码。只有 `11483` 会走「重修成绩1/2」列分支，本校走 补考/重修 |
| `cjlrxn` | `2026` | 成绩录入学年 |
| `cjlrxq` | `3` | 成绩录入学期（3=第一学期，12=第二学期） |
| `bkcjlrxn` | `2026` | 补考成绩录入学年 |
| `bkcjlrxq` | `3` | 补考成绩录入学期 |
| `xscjcxkz` | `0` | 学生成绩查询控制 |
| `cjcxkzzt` | `0` | |
| `cjztkz` | `0` | |
| `cjzt` | 空 | |

原生实现应先 GET 首页 HTML，从中解析这 8 个参数（`cjlrxn`…`cjzt`），不要写死：它们随学期变化。

---

## 2. 首屏统计区（GPA / 门数）

服务端直出 HTML，节点为 `#alertBox`：

```html
<div role="alert" id="alertBox">
  <font size="2px" style="font-weight: bold"><NAME>同学，您的课程修读情况：(统计时间2026-10-02 00:12:49之前有效)</font>
  <font size="2px">所有主修课程<a class="clj" name="showGpa">平均学分绩点</a>（GPA）：<font size="2px" style="color: red;">2.544</font></font>&nbsp;
  <font size="2px"> 计划总课程 91门      通过23门，<font size="2px" style="color: red;">未通过 1门</font>；未修54门；</font> <font size="2px" style="color: blue;"> 在读13门！</font>
  <font size="2px"> 计划外：      通过1门，</font><font size="2px" style="color: red;">未通过 0门</font>
</div>
```

innerText（压缩空白后）：
`<NAME>同学，您的课程修读情况：(统计时间YYYY-MM-DD HH:mm:ss之前有效) 所有主修课程平均学分绩点（GPA）：2.544 计划总课程 91门 通过23门，未通过 1门；未修54门； 在读13门！ 计划外： 通过1门，未通过 0门`

建议用正则从 innerText 解析：
- 统计时间：`统计时间(.+?)之前有效`
- GPA：`a[name=showGpa]` 后面紧邻的 `<font>` 文本（页面 JS 也是 `$(this).next().text()`）
- `计划总课程\s*(\d+)门`、`通过(\d+)门`、`未通过\s*(\d+)门`、`未修(\d+)门`、`在读(\d+)门`
- `计划外：\s*通过(\d+)门`、`未通过\s*(\d+)门`（第二组）

**注意**：首屏 HTML 里**没有**「总要求学分 / 总获得学分」的汇总，学分数据只在树节点上（§3）。姓名出现在这里，原生页面不要显示或记录它。

---

## 3. 学分要求树（课程类别 / 模块）

### 3.1 生成方式

树**不是**直出 DOM，而是首屏 HTML 里一段约 280 KB 的 inline `<script>`（`jQuery(function($){ ... loadKc(); loadJd(); zTree(); loadBtn(); })`），按节点依次把 HTML 字符串 `.appendTo()` 到父节点。每个节点都生成 4 个分支模板（只要求学分 / 只要求门次 / 两者都要求 / 都不要求），由 `if('56.0' != '' && '' == '')` 这类字面量条件选出一个。要做原生解析，有两种思路：
1. 用正则从 inline script 抽取每个节点**第一次出现**的属性串（推荐；属性含义见 3.2。4 个分支模板里的属性串相同，只有文案不同）；
2. 在隐藏 WebView 执行后读 DOM（不推荐）。

根容器 id 是 `ul<XH>start`（含学号）。

### 3.2 渲染后的 DOM 结构（单个节点）

```html
<li id="li{ID}" class="" fxfyqjd_id="{PARENT_ID}" xfyqzjdgx="{GX}">
  <div class="title" data-content="" xfyqjd_id="{ID}" jdkcsx="{SX}" leaf="" sfmjd="{MJD}">
    <p class="title1" id="p{ID}" yxxf="{已获学分}" yqzdxf="{要求最低学分}">
      {节点名}&nbsp;要求学分:56.0&nbsp;获得学分:32.0&nbsp;&nbsp;未获得学分:24.0&nbsp;
      <span id="showKc{ID}">
        <!-- 末节点 sfmjd=1 时 -->
        <a href="javascript:;" class="more">共（<font name="zms">39</font>）门 通过（<font name="yxmc">16</font>）门<span class="glyphicon glyphicon-chevron-down"></span></a>
      </span>
      <!-- 非末节点时改为 <span class="zt1">并且|或者</span> -->
    </p>
    <span id="thzt{ID}" value="0,0,0"></span>   <!-- 替代状态 -->
    <i id="xfzt{ID}" class="zt3 zt31" title="学分未满"></i>
  </div>
  <div class="more_con" id="kcxx{ID}">
    <table class="table text-center"><thead>…</thead><tbody id="tbody{ID}"><!-- XHR 行 --></tbody></table>
  </div>
  <ul id="ul{ID}"> <!-- 子节点 --> </ul>
</li>
```

属性含义：

| 属性 | 含义 |
|---|---|
| `xfyqjd_id` | 学分要求节点 ID（32 位 hex），XHR 主键 |
| `fxfyqjd_id` | 父节点 ID |
| `xfyqzjdgx` | 子节点关系：`0`=或者，`1`=并且，`2/3/4`=或者2/3/4，空/其它=并且（`getJdgx`） |
| `jdkcsx` | 节点课程属性：`1`=课程，`2`=课程类别，`3`=课程归属，`4`=课程组；**决定调哪个 XHR** |
| `sfmjd` | 是否末节点（`1` 才挂课程表、才发 XHR） |
| `yxxf` / `yqzdxf` | 已获学分 / 要求最低学分；前端据此算 `xfzt`：`<` 学分未满(zt31)，`=` 学分已满(zt33)，`>` 学分超出(zt32) |
| `thzt` value | `"a,b,c"`；含 `1`=校外课程替代节点，`2`=校内课程替代节点，`3`=节点替代节点（`checkThzt`） |
| `zms` / `yxmc` | 共 N 门 / 通过 N 门。**`zms` 由前端按 XHR 返回行数计算**（`jdkcsx=1` 时只数 `KCZT=1` 的行）；`yxmc` 由服务端写在 script 里（`jdkcsx=4` 的节点会被前端用 XDZT∈{4,5,6} 重算） |

门次要求分支的文案是 `要求门次:{n}&nbsp;达到要求:{m}&nbsp;&nbsp;未达到要求:{k}`。

### 3.3 本账号实际树（标签与数值为真实结构，ID 为服务端节点 ID）

```
主修                       xfyqjd_id=…C27E  (根, 非末)
├─ 必修课合计  要求120.0 获得44.5 未获75.5  并且   …C27F  sfmjd=0
│  ├─ 其他必修课  要求56.0 获得32.0   jdkcsx=1 共39门 通过16   …C280
│  ├─ 专业教育类  要求42.0 获得9.5    jdkcsx=1 共18 通过4     …C2A9
│  └─ 实践环节    要求22.0 获得3.0    jdkcsx=1 共9  通过2     …C2BC
├─ 选修课合计  要求31.0 获得0.0  并且                       …C2C6
│  ├─ 专业模块课  要求18.0  jdkcsx=1 共10 通过0             …C2C7
│  ├─ 专业任选课  要求9.0   jdkcsx=1 共13 通过0             …C2D2
│  └─ 素质拓展    要求4.0   jdkcsx=1 共1  通过0             …C2E0
└─ 校通识课合计 要求9.0 获得2.0 并且                        …C2E2
   ├─ “四史”类    要求1.0  jdkcsx=4 共0                     …C2E5
   ├─ 艺术类      要求2.0  jdkcsx=4 共0                     …C2EA
   ├─ 人文社科类  要求2.0  jdkcsx=4 共0                     …C2EC
   ├─ 自然科学类  要求2.0 获得2.0 jdkcsx=4 共1 通过1 (学分已满) …C2EF
   └─ 健康与生活类 要求2.0 jdkcsx=4 共0                     …C2E3
其他课程      xfyqjd_id=qtkcxfyq   jdkcsx=1 共1 通过1   (计划外/未归类)
创新创业情况  xfyqjd_id=cxcyqkxfyq (尚无数据信息)          不发 XHR
```

完整节点 ID 均形如 `2F7FB60CC2xx8277E063150B0A0A612B`（属于培养方案，不是个人标识）。

两个**特殊根节点**（固定 ID）：
- `qtkcxfyq`：「其他课程」，即计划外/未归类课程。文案为 `其他课程` + `共（n）门 通过（m）门`，没有学分要求（`yqzdxf=""`），不做 `xfzt`/`thzt` 检查。
- `cxcyqkxfyq`：「创新创业情况」。没有数据时文案为 `创新创业情况(尚无数据信息)`，也没有 `a.more`，所以**不会发请求**。表头另有「课程归属/课程组: 」行，有数据时请求形态**本次未抓到**。

---

## 4. 课程明细 XHR

页面加载时 `loadKc()` 把 `ajaxSetup({async:false})` 设为**同步**，对每个末节点（`.treeview .title a.more`）逐个 POST，共 13 次。展开/收起（`a.more` click）只做 `slideToggle`，**不会再发请求**。

### 4.1 端点选择

| 条件 | 端点 | 行渲染 |
|---|---|---|
| `xfyqjd_id == 'qtkcxfyq'` | `POST /jwglxt/xsxy/xsxyqk_cxJxzxjhxfyqKcxx.html` | `setTbodyHtml` |
| `jdkcsx == '1'` | `POST /jwglxt/xsxy/xsxyqk_cxJxzxjhxfyqKcxx.html`（教学计划课程） | `setTbodyHtml` |
| 其它（本校实际为 `jdkcsx == '4'` 课程组） | `POST /jwglxt/xsxy/xsxyqk_cxJxzxjhxfyqFKcxx.html`（非计划课程/课程组已修） | `setTbodyHtml_Fkc` |

### 4.2 请求

```
POST /jwglxt/xsxy/xsxyqk_cxJxzxjhxfyqKcxx.html?gnmkdm=N105515&su=<XH>
Content-Type: application/x-www-form-urlencoded;charset=UTF-8
Accept: application/json, text/javascript, */*; q=0.01
X-Requested-With: XMLHttpRequest
Referer: https://jwzx.zjxu.edu.cn/jwglxt/xsxy/xsxyqk_cxXsxyqkIndex.html?gnmkdm=N105515&layout=default&su=<XH>
Origin: （同源）
Cookie: （已删；需正方 JSESSIONID 等会话 Cookie）

xfyqjd_id=2F7FB60CC2808277E063150B0A0A612B&cjlrxn=2026&cjlrxq=3&bkcjlrxn=2026&bkcjlrxq=3&xscjcxkz=0&cjcxkzzt=0&cjztkz=0&cjzt=
```

- 不传 `xh_id`（身份取自会话）。不传 `csrftoken`。
- `FKcxx` 的 body 字段与上面完全相同。
- 响应：`200 application/json;charset=UTF-8`，`X-Powered-By: Servlet/3.0 JSP/2.2 (ZFSOFT-SERVER …)`，body 是 **JSON 数组**（没有分页包装）。空结果为 `[]`。

### 4.3 响应字段

一共 92 条记录，下面是字段并集（「出现」列是 92 条里带该字段的条数，字段为空时服务端直接省略 key）：

| 字段 | 类型 | 出现 | 含义 / 样例 |
|---|---|---|---|
| `KCH_ID` | string | 92 | 课程号 ID（可能是数字串 `11182`，也可能是 32 位 hex） |
| `KCH` | string | 92 | 课程代码 `459000115` |
| `KCMC` | string | 92 | 课程名称 `高等数学C1` |
| `KCYWMC` | string | 92 | 英文名（可能被截断，尾部带空格） |
| `XDZT` | string | 92 | 修读状态，见 4.4 |
| `KCZT` | **number 或 string** | 91 | Kcxx 返回 `1`（number），FKcxx 返回 `"1"`（string）。前端用 `tr[kczt='1']` 计门数 |
| `XF` | string | 92 | 学分 `"4"` / `"1.0"` / `"0"`（格式不统一，要按 double 解析） |
| `XSXXXX` | string | 91 | 学时信息 `理论(2.0)-实验(3.0)` / `理论(2.0)-上机(1.0)-线上(1.0)` / `实践(4.0)` |
| `KCXZMC` | string | 92 | 课程性质：`必修课` / `选修课` / `公共选修课` |
| `KCLBMC` | string | 92 | 课程类别：`通识必修课` / `学科基础课` / `公共基础课` / `素质拓展` / `任选课` … |
| `KCLBDM` | string | 30 | 课程类别代码 `01` / `12` / `14` / `29` / `31` |
| `SFJHKC` | string | 92 | 是否计划课程 `是` / `否`（`qtkcxfyq` 里为 `否`） |
| `JYXDXNM` | string | 90 | 建议修读学年码 `2026` |
| `JYXDXNMC` | string | 90 | 建议修读学年名 `2026-2027` |
| `JYXDXQM` | string | 90 | 建议修读学期码 `3` / `12` |
| `JYXDXQMC` | string | 90 | 建议修读学期名 `1` / `2` |
| `XNM` | string | 25 | 成绩学年码（有成绩才有） |
| `XNMC` | string | 25 | 成绩学年名 `2025-2026` |
| `XQM` | string | 25 | 成绩学期码 `3` / `12` |
| `XQMMC` | string | 25 | 成绩学期名 `1` / `2` |
| `CJ` | string | 24 | 成绩 `"80.5"`（可能是等级制文字，本次未见） |
| `MAXCJ` | string | 25 | 最大成绩 |
| `JD` | **number** | 25 | 绩点 `1.7` / `0`（number，不是 string） |
| `MBKCJ` | string | 1 | 最高补考成绩（表头「补考」） |
| `MCXCJ` | string | 1 | 最高重修成绩（表头「重修」） |
| `CXCJ1` / `CXCJ2` | string | 1 | 重修成绩1/2（仅 `xxdm=11483` 的学校显示；本校也会返回） |

前端表格列（本校 `xxdm=10354`）：修读状态 | 成绩学年(`XNMC`) | 学期(`XQMMC`) | 课程号(`KCH`) | 课程名称 | 学时(`XSXXXX`) | 课程性质 | 学分 | 课程类别 | 最大成绩 | 绩点 | 成绩 | 补考(`MBKCJ`) | 重修(`MCXCJ`) | 建议修读学年 | 学期。`FKcxx` 的行没有最后两列。

### 4.4 XDZT（修读状态）

| 值 | 含义 | 本次出现 |
|---|---|---|
| `1` | 在修 | ✔（无 XNM/CJ） |
| `2` | 未过 | ✔（有 CJ / MBKCJ） |
| `3` | 未修 | ✔（只有建议修读学年/学期） |
| `4` | 已修（通过） | ✔ |
| `5` | 校内被替代课程 | ✘ |
| `6` | 校内课程替代 | ✘ |
| `7` | 校内课程替代节点 | ✘ |
| `8` | 校外课程替换节点 / 校外认定课程 | ✘ |
| `9` | 校内被认定课程（学分认定） | ✘ |
| `10` | 学业预警不审核课程 | ✘ |

「已修/未修/在修」不是独立接口，而是同一响应里按 `XDZT` 分组；「未归类课程」就是 `qtkcxfyq` 节点（同一个 `Kcxx` 端点）。

### 4.5 样例（数值示意）

```json
// Kcxx · XDZT=4 已修
{"KCH_ID":"11182","KCH":"11182","KCMC":"体育1","KCYWMC":"Gym Lessons 1","XDZT":"4","KCZT":1,
 "XF":"1.0","XSXXXX":"理论(2.0)","KCXZMC":"必修课","KCLBMC":"通识必修课","KCLBDM":"01","SFJHKC":"是",
 "XNM":"2025","XNMC":"2025-2026","XQM":"3","XQMMC":"1","CJ":"70","MAXCJ":"70","JD":2.0,
 "JYXDXNM":"2025","JYXDXNMC":"2025-2026","JYXDXQM":"3","JYXDXQMC":"1"}

// Kcxx · XDZT=2 未过（带补考成绩）
{"KCH_ID":"F52F…937E","KCH":"459000115","KCMC":"高等数学C1","XDZT":"2","KCZT":1,"XF":"4",
 "XNM":"2025","XNMC":"2025-2026","XQM":"3","XQMMC":"1","CJ":"55","MAXCJ":"55","MBKCJ":"50","JD":0, …}

// Kcxx · XDZT=1 在修 / XDZT=3 未修：没有 XNM/XNMC/XQM/XQMMC/CJ/MAXCJ/JD
{"KCH_ID":"11186","KCH":"11186","KCMC":"体育3","XDZT":"3","KCZT":1,"XF":"1",
 "JYXDXNM":"2026","JYXDXNMC":"2026-2027","JYXDXQM":"3","JYXDXQMC":"1", …}

// FKcxx · 课程组（KCZT 为 string，没有 JYXD*）
{"KCH_ID":"28614","KCH":"28614","KCMC":"3D打印技术与应用H","XDZT":"4","KCZT":"1","XF":"2.0",
 "KCXZMC":"公共选修课","KCLBMC":"任选课","KCLBDM":"14","SFJHKC":"是",
 "XNM":"2025","XNMC":"2025-2026","XQM":"12","XQMMC":"2","CJ":"75","MAXCJ":"75","JD":2.5}

// Kcxx · qtkcxfyq 其他课程（计划外，SFJHKC=否，含重修）
{"KCH_ID":"124A…ACDE","KCH":"459000174","KCMC":"高等数学CⅠ","KCYWMC":"Advanced Mathematics CⅠ",
 "XDZT":"4","XF":"4.0","XSXXXX":"理论(2.0)-线上(3.0)","KCXZMC":"必修课","KCLBMC":"通识必修课","KCLBDM":"31",
 "SFJHKC":"否","XNM":"2025","XNMC":"2025-2026","XQM":"12","XQMMC":"2",
 "MAXCJ":"70","CXCJ1":"70","MCXCJ":"70","JD":2}
```

（`qtkcxfyq` 这条**没有 `CJ` 和 `KCZT`**，也没有 `JYXD*`，成绩只在 `MAXCJ`/`CXCJ1`/`MCXCJ` 里。解析时要容忍字段缺失。）

---

## 5. 二级弹窗端点（点击触发，本次只确认了端点）

| 触发 | 端点 | 参数 | 返回 |
|---|---|---|---|
| 点击「平均学分绩点」 | `POST /jwglxt/xsxy/xsxyqk_cxShowGpaView.html` | `gpa=<GPA>` | HTML 片段，Tab：`xsxyqk_cxKczxAllIndex.html`（各课程性质，GET）/ `xsxyqk_cxKczxOnlyIndex.html`（指定课程性质）。里面是 jqGrid（`#syzxtabGrid`），**数据接口本次未抓** |
| 点击修读状态图标（XDZT 1/2/4） | `POST /jwglxt/xsxy/xsxyqk_cxKcxdxx.html` | `xdzt, kch_id, xnm, xqm, cjlrxn, cjlrxq, bkcjlrxn, bkcjlrxq, xscjcxkz, cjcxkzzt, cjztkz, cjzt, xfyqjd_id` | HTML 外壳 + `cxKcxdxx.js`。表格数据走 jqGrid：`POST /jwglxt/xsxy/xsxyqk_cxKcxdxx.html?doType=query`（同参数 + jqGrid 分页参数），列：已修/未过 → `XNMMC, XQMC, KCH, KCMC, XF, CJXZMC, CJ, CJBZ`；在修 → `XNMMC, XQMC, SKSJ, SKDD, SKJS, KCH, KCMC, XF, ZHXS`。**`doType=query` 的响应本次未抓** |
| 课程号链接 | `GET /jwglxt/jxjhgl/common_cxKcJbxx.html?id=<KCH_ID>` | | 课程基本信息 HTML |
| 替代图标 XDZT 5/6/7 | `xsxyqk_cxXsKcthSq.html`（`kch_id, kcthzbm=xnkc`） | | 未抓 |
| XDZT 9 | `xsxyqk_cxDgshCjxfrdxx.html`（`kcthzbm=xfrd`） | | 未抓 |
| XDZT 8 | `xsxyqk_cxXwtdView.html`（`kcthzbm=xwktjd`） | | 未抓 |
| thzt 节点替代 | `xsxyqk_cxJdtdView.html`（`xfyqjd_id, provenance=xsxyqkcx`） | | 未抓 |
| 打印申请表 `#btn_sqb` | `POST xsxyqk_sqbBysqbSubmit.html` | | 本页没有该按钮；**有副作用（生成 PDF），不要调用** |

---

## 6. 给原生实现的要点

1. 一次 GET 首页 HTML，即可拿到：①隐藏参数（§1）②`#alertBox` 统计（§2）③inline script 里的树结构和每个节点的 `yxxf/yqzdxf/jdkcsx/sfmjd/xfyqzjdgx/thzt/yxmc`（§3）。
2. 对每个 `sfmjd=1` 的末节点（`cxcyqkxfyq` 无数据时除外），按 `jdkcsx` 选择 `Kcxx` 或 `FKcxx` 发 POST。必须带 `X-Requested-With: XMLHttpRequest` 和 `Referer`。原页面是串行同步请求，原生端建议串行或限制并发（教务有反爬）。
3. 统计「共 n 门」：`jdkcsx=1` 只数 `KCZT==1`（number 和 string 都要兼容），`qtkcxfyq`/`FKcxx` 数全部行；「通过」：`XDZT==4`（FKcxx 再加 5、6）。
4. JSON 字段缺失表示空值。`XF` 是 string，`JD` 是 number，`KCZT` 类型不固定。
5. `#alertBox` 里有姓名、根容器 id 里有学号，解析时只取需要的数字，不要缓存或记录原文。
6. 直连形态、`cxcyqkxfyq` 有数据时、XDZT 5–10、GPA 明细 grid、`doType=query` 都**未实测**。
