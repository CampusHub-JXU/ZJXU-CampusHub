# 学生学业情况查询（正方 xsxyqk）接口协议

> 2026-10-02 在 Android 模拟器 debug 包的教务 WebView（WebVPN 形态）经 CDP 抓取。本文所有学号 / 姓名已替换，GPA、学分、门数、成绩均为**假数据**，只保留结构。直连形态路径相同（去掉 WebVPN 前缀），**未实测**。实现：`lib/features/academic_progress/`。

## 1. 入口

| 项 | 值 |
|---|---|
| 菜单 | 信息查询 → 学生学业情况查询 |
| gnmkdm | `N105515` |
| 首页 | `GET /jwglxt/xsxy/xsxyqk_cxXsxyqkIndex.html?gnmkdm=N105515&layout=default&su=<XH>`，`text/html`，约 300 KB |
| 课程明细 | `POST /jwglxt/xsxy/xsxyqk_cxJxzxjhxfyqKcxx.html?gnmkdm=N105515&su=<XH>`（计划课程 / 其他课程） |
| 课程组明细 | `POST /jwglxt/xsxy/xsxyqk_cxJxzxjhxfyqFKcxx.html?gnmkdm=N105515&su=<XH>`（`jdkcsx` ≠ 1） |

WebVPN 下 XHR URL 会被 wengine 改写并附带 `vpn-12-o2-jwzx.zjxu.edu.cn` query；`/wengine-vpn/cookie` 请求与业务无关。

## 2. 首页内容

### 2.1 隐藏参数（课程明细必传，随学期变化，不能写死）

`#form` 下的 `cjlrxn`（成绩录入学年）、`cjlrxq`（3=第一学期，12=第二学期）、`bkcjlrxn`、`bkcjlrxq`、`xscjcxkz`、`cjcxkzzt`、`cjztkz`、`cjzt`。另有 `xh_id`（XHR 不传）、`xxdm`（学校代码 `10354`）、`csrftoken`（本页 XHR 不传）。

### 2.2 `#alertBox` 统计（服务端直出）

```html
<div role="alert" id="alertBox">
  <font ...>{姓名}同学，您的课程修读情况：(统计时间2026-01-01 00:00:00之前有效)</font>
  <font ...>所有主修课程<a class="clj" name="showGpa">平均学分绩点</a>（GPA）：<font ...>3.000</font></font>&nbsp;
  <font ...> 计划总课程 90门      通过30门，<font ...>未通过 2门</font>；未修45门；</font> <font ...> 在读13门！</font>
  <font ...> 计划外：      通过2门，</font><font ...>未通过 1门</font>
</div>
```

GPA 取 `a[name=showGpa]` 的下一个元素（与页面 JS 一致）；门数用正则从文本取，「计划外：」之后为第二组。首页没有总要求 / 总获得学分汇总。姓名不得进入模型或日志。

### 2.3 学分要求树（inline script）

树由首页一段约 280 KB 的 `jQuery(function($){ … loadKc(); loadJd(); zTree(); loadBtn(); })` 逐节点 `appendTo` 生成。每个节点固定一段代码（约 198 行），以

```js
if($("#ul{父ID}").size()==0&&'{父ID}'!='')//节点没有找到父节点ul，二级根节点
```

开头，结构为 if（① 父 ul 不存在）/ else-if（② 根节点）/ else-if（③ `qtkcxfyq`）/ else-if（④ `cxcyqkxfyq`）/ else（⑤ 追加到已有父 ul）。①、⑤ 各有 4 个文案模板，由 `if('{要求学分}' != '' && '{要求门次}' == '')` 这类字面量条件选择；同一节点所有模板的属性串相同：

```html
<li id='li{ID}' class='' fxfyqjd_id='{父ID}' xfyqzjdgx='{GX}' …>
  <div class='title' data-content='' xfyqjd_id='{ID}' jdkcsx='{SX}' leaf='' sfmjd='{MJD}' >
    <p class='title1' id='p{ID}' yxxf='{已获学分}' yqzdxf='{要求最低学分}' >{名称}&nbsp;要求学分:56.0&nbsp;获得学分:40.0&nbsp;&nbsp;未获得学分:16.0&nbsp;…
```

② 根节点分支带 `data-content='{名称}'`（解析器取节点名的位置）。末节点的 `a.more` 拼接串里直接写死通过门数：`通过（<font name='yxmc'>20</font>）门`；③ 其他课程分支同位置是 `name='tgms'`、由前端计算。

| 属性 | 含义 |
|---|---|
| `xfyqjd_id` | 节点 ID（32 位 hex，属培养方案，非个人标识），课程明细主键 |
| `fxfyqjd_id` | 父节点 ID；顶层为空 |
| `xfyqzjdgx` | 子节点关系：`0`=或者，`2/3/4`=或者N，其它（含 `1`、空）=并且（`getJdgx`）；非末节点实测为 `1` |
| `jdkcsx` | 1=课程，2=课程类别，3=课程归属，4=课程组；非末节点为空 |
| `sfmjd` | `1`=末节点（挂课程表、发请求） |
| `yxxf` / `yqzdxf` | 已获 / 要求最低学分；前端比较得 学分未满 / 已满 / 超出 |
| `thzt` value | `"a,b,c"`：1=校外课程替代，2=校内课程替代，3=节点替代 |

特殊顶层节点（固定 ID）：`qtkcxfyq`「其他课程」（计划外 / 未归类，无学分要求，走 `Kcxx`）；`cxcyqkxfyq`「创新创业情况」（无数据时文案「(尚无数据信息)」，不发请求；有数据时的请求形态**未抓到**）。顶层「主修」的要求学分字面量为 `0.0`，只是容器。

实测树形（假数据）：主修 → 必修课合计（其他必修课 / 专业教育类 / 实践环节，`jdkcsx=1`）、选修课合计（专业模块课 / 专业任选课 / 素质拓展，`jdkcsx=1`）、校通识课合计（“四史”类 / 艺术类 / 人文社科类 / 自然科学类 / 健康与生活类，`jdkcsx=4`）；外加 其他课程、创新创业情况。

## 3. 课程明细 XHR

页面 `loadKc()` 把 `ajaxSetup({async:false})` 设为同步，对每个末节点逐个 POST（实测 13 次）；展开 / 收起不再请求。原生端同样串行。

```
POST …/xsxy/xsxyqk_cxJxzxjhxfyqKcxx.html?gnmkdm=N105515&su=<XH>
Content-Type: application/x-www-form-urlencoded;charset=UTF-8
X-Requested-With: XMLHttpRequest
Referer: …/xsxy/xsxyqk_cxXsxyqkIndex.html?gnmkdm=N105515&layout=default&su=<XH>

xfyqjd_id={ID}&cjlrxn=2026&cjlrxq=3&bkcjlrxn=2026&bkcjlrxq=3&xscjcxkz=0&cjcxkzzt=0&cjztkz=0&cjzt=
```

响应 `200 application/json`，body 为 **JSON 数组**（无分页包装），空为 `[]`。字段为空时服务端直接省略 key。

| 字段 | 类型 | 含义 |
|---|---|---|
| `KCH_ID` / `KCH` / `KCMC` / `KCYWMC` | string | 课程 ID / 代码 / 名称 / 英文名 |
| `XDZT` | string | 修读状态，见下表 |
| `KCZT` | **number 或 string** | `Kcxx` 返回 `1`，`FKcxx` 返回 `"1"`；`jdkcsx=1` 节点「共 n 门」只数 `KCZT==1`；计划外行可缺失 |
| `XF` | string | 学分，格式不统一（`"4"` / `"1.0"`） |
| `XSXXXX` | string | 学时 `理论(2.0)-实验(3.0)` |
| `KCXZMC` / `KCLBMC` / `KCLBDM` | string | 课程性质 / 类别 / 类别代码 |
| `SFJHKC` | string | 是否计划课程 `是` / `否` |
| `XNMC` / `XQMMC`（`XNM` / `XQM`） | string | 成绩学年 / 学期（有成绩才有） |
| `CJ` / `MAXCJ` | string | 成绩 / 最大成绩；计划外重修行可只有 `MAXCJ` |
| `JD` | **number** | 绩点 |
| `MBKCJ` / `MCXCJ` / `CXCJ1` / `CXCJ2` | string | 最高补考 / 最高重修 / 重修成绩 1、2 |
| `JYXDXNMC` / `JYXDXQMC` | string | 建议修读学年 / 学期 |

| `XDZT` | 含义 | 实测 |
|---|---|---|
| 1 | 在修 | ✔ |
| 2 | 未过 | ✔ |
| 3 | 未修 | ✔ |
| 4 | 已修（通过） | ✔ |
| 5 / 6 / 7 | 校内被替代 / 课程替代 / 替代节点 | ✘ |
| 8 | 校外认定 | ✘ |
| 9 | 学分认定 | ✘ |
| 10 | 学业预警不审核 | ✘ |

「通过」= `XDZT==4`（课程组再加 5、6）。「已修 / 未修 / 在修」不是独立接口，而是同一响应按 `XDZT` 分组。

## 4. 未覆盖的二级端点（只确认了 URL，未实现）

- `POST xsxyqk_cxShowGpaView.html`（`gpa=`）→ GPA 明细弹窗（jqGrid 数据接口未抓）。
- `POST xsxyqk_cxKcxdxx.html`（`xdzt, kch_id, xnm, xqm, …`）及其 `doType=query` → 课程修读详情（响应未抓）。
- `GET jxjhgl/common_cxKcJbxx.html?id=<KCH_ID>` → 课程基本信息 HTML。
- 替代 / 认定弹窗：`xsxyqk_cxXsKcthSq.html`、`xsxyqk_cxDgshCjxfrdxx.html`、`xsxyqk_cxXwtdView.html`、`xsxyqk_cxJdtdView.html`。
- `POST xsxyqk_sqbBysqbSubmit.html`：生成申请表 PDF，**有副作用，不要调用**。
