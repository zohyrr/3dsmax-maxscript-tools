/*
    贴图诊断与批量重命名工具  ——  3ds Max 2022 (MAXScript 原生面板)

    流程：第一步 诊断（只读）
          -> 第二步 选择要改的文件（搜索 / 全选 / Shift 区间 / Ctrl 多选）
          -> 第三步 生成预览对照表
          -> 第四步 确认执行（只改预览表里的项）

    命名：前缀_序号_类型.扩展名（可关类型后缀）；序号只在「要改的项」之间连续分配。

    防重名：生成预览时会检查目标名是否已被其他文件占用，
            被占用的文件会自动并入改名清单重新编号，直到没有冲突；
    防改名环：硬盘改名分两阶段（先改成 __tex_tmp_N 临时名，再改成最终名），
            所以 A->B、B->C 这类循环改名不会互相覆盖。

    类型后缀仅识别：_d 基础色/漫反射、_n 法线、_r 粗糙度；识别不到不加。

    运行：菜单 脚本(S) -> 运行脚本(R)... 选择本 .ms 文件。

*/

-- 支持的贴图扩展名（不含点）（MAXScript 顶层不能用 local）
extList = #("jpg","jpeg","png","tga","bmp","tif","tiff","hdr","exr")

-- 材质槽位 -> 类型后缀 定义：#(槽位属性名, 后缀)
slotDefs = #(
    #("base_color_map", "_d"),
    #("diffuse_map",    "_d"),
    #("normal_map",     "_n"),
    #("roughness_map",  "_r")
)

-- 两阶段改名的临时名前缀
tmpPrefix = "__tex_tmp_"


-- ====================== 通用小工具 ======================

fn baseName f = ( getFilenameFile f + getFilenameType f )

fn shortPath p maxLen =
(
    if p == undefined then ""
    else if p.count <= maxLen then p
    else "..." + (substring p (p.count - maxLen + 1) maxLen)
)

fn lookupPair arr key =
(
    for p in arr do
    (
        if p[1] == key do return p[2]
    )
    undefined
)

fn hasName arr n =
(
    for x in arr do
    (
        if x == n do return true
    )
    false
)

-- 名称是否匹配关键字（空关键字视为全部匹配，大小写不敏感，支持 * 通配）
fn matchKey nm key =
(
    if key == undefined or key == "" then true
    else (matchPattern nm pattern:("*" + key + "*"))
)


-- ====================== 场景采集 ======================

fn collectBitmaps =
(
    getClassInstances BitmapTexture processAllAnimatables:true
)

fn walkMaterialSlots m sufList =
(
    if m == undefined do return()

    for s in slotDefs do
    (
        local map = undefined
        try ( map = getProperty m s[1] ) catch ()
        if map != undefined and classOf map == BitmapTexture do
        (
            if map.filename != undefined and map.filename != "" do
                append sufList #(baseName map.filename, s[2])
        )
    )

    -- Standard 等材质的 numSubs 含贴图槽位，getSubMtl 会越界，逐个 try 跳过
    local nSubs = 0
    try ( nSubs = m.numSubs ) catch ()
    for i = 1 to nSubs do
    (
        local sub = undefined
        try ( sub = getSubMtl m i ) catch ()
        if sub != undefined do walkMaterialSlots sub sufList
    )
)

fn buildSuffixList =
(
    local sufList = #()
    if sceneMaterials != undefined do
        for m in sceneMaterials do walkMaterialSlots m sufList
    sufList
)

fn sceneNameList =
(
    local names = #()
    for b in collectBitmaps() do
    (
        if b.filename != undefined and b.filename != "" do
            append names (baseName b.filename)
    )
    names
)


-- ====================== 第一步：诊断（只读） ======================

-- 是否 3ds Max 安装目录自带的系统贴图（例如 uvwunwrap\uv_checker.png 棋盘格）
fn isSystemMap f =
(
    if f == undefined or f == "" then false
    else
    (
        local isSys = (matchPattern f pattern:((getDir #maxroot) + "*"))
        if (stricmp (getFilenameFile f) "uv_checker") == 0 do isSys = true
        isSys
    )
)

-- 返回 #(数据行, 唯一文件数, 位图实例数, 缺失唯一数, 系统贴图数)
-- 数据行 = #(文件名, 实例数, 是否缺失, 是否系统)
fn scanDiag =
(
    local bmps = collectBitmaps()
    local names = #()
    local counts = #()
    local missFlags = #()
    local sysFlags = #()
    local missUnique = 0
    local sysUnique = 0

    for b in bmps do
    (
        local f = b.filename
        local nm = ""
        local miss = 1
        local sys = 0

        if f == undefined or f == "" then
            nm = "(空文件名)"
        else
        (
            nm = baseName f
            if doesFileExist f then miss = 0 else miss = 1
            if isSystemMap f then sys = 1
        )

        local p = findItem names nm
        if p == 0 then
        (
            append names nm
            append counts 1
            append missFlags miss
            append sysFlags sys
        )
        else
        (
            counts[p] = counts[p] + 1
            if sys == 1 do sysFlags[p] = 1
        )
    )

    -- 三组排序：缺失置顶，其次普通，系统贴图垫底
    local missNames = #()
    local okNames = #()
    local sysNames = #()
    for i = 1 to names.count do
    (
        if sysFlags[i] == 1 then
        (
            append sysNames names[i]
            sysUnique += 1
        )
        else if missFlags[i] == 1 then
        (
            append missNames names[i]
            missUnique += 1
        )
        else
            append okNames names[i]
    )
    sort missNames
    sort okNames
    sort sysNames

    local rows = #()
    for nm in missNames do append rows #(nm, counts[findItem names nm], 1, 0)
    for nm in okNames do append rows #(nm, counts[findItem names nm], 0, 0)
    for nm in sysNames do append rows #(nm, counts[findItem names nm], 0, 1)

    #(rows, names.count, bmps.count, missUnique, sysUnique)
)


-- ====================== 第二步：文件枚举 ======================

fn listFiles folder =
(
    local files = #()
    for ext in extList do
    (
        local fs = getFiles (folder + "*." + ext)
        for f in fs do append files f
    )
    sort files
)


-- ====================== 第三/四步：映射与两阶段改名 ======================

-- 按「待改集合」生成映射，并自动把目标名冲突的外部文件并入集合。
-- 返回 #(全部行, 自动并入数, 集合总数)；全部行 = #(旧名, 新名, 引用标记)
fn planRename folder startFiles prefix startNo digits useSuffix sufList sceneNames =
(
    local files = #()
    for f in startFiles do append files f
    sort files

    local rows = #()
    local added = 0
    local changed = true
    local pass = 0

    while changed and pass < 40 do
    (
        changed = false
        pass += 1

        -- 生成映射
        rows = #()
        local idx = startNo
        for f in files do
        (
            local oldName = baseName f
            local fileExt = getFilenameType f
            local suf = ""
            if useSuffix do
            (
                local hit = lookupPair sufList oldName
                if hit != undefined do suf = hit
            )
            local numStr = idx as string
            while numStr.count < digits do numStr = "0" + numStr

            local isRef = hasName sceneNames oldName
            local tag = "[未引用]"
            if isRef then tag = "[已引用]"
            append rows #(oldName, (prefix + numStr + suf + fileExt), tag)
            idx += 1
        )

        -- 冲突检查：目标已存在、不是自己、且该文件不在待改集合里 -> 自动并入
        for r in rows do
        (
            local srcPath = folder + r[1]
            local dstPath = folder + r[2]
            if srcPath != dstPath and doesFileExist dstPath and not (hasName files dstPath) do
            (
                append files dstPath
                added += 1
                changed = true
            )
        )

        if changed do sort files
    )

    #(rows, added, files.count)
)

-- 两阶段改名 + 同步场景；返回 #(改名数, 同步处数, 可匹配数, 失败数)
fn doRename folder rows =
(
    if rows.count == 0 do return #(0, 0, 0, 0)

    local namesInScene = sceneNameList()
    local matched = 0
    for r in rows do
    (
        if hasName namesInScene r[1] do matched += 1
    )

    -- 保护：选中的项在场景里全都未被引用，则不动硬盘
    if matched == 0 do return #(0, 0, 0, 0)

    theHold.Begin()
    local tmpList = #()      -- #(原文件名, 临时完整路径, 最终文件名)
    local renamed = 0
    local failed = 0

    try
    (
        -- 阶段 1：全部改成临时名（打破循环改名与互相占用）
        local seq = 0
        for r in rows do
        (
            local oldPath = folder + r[1]
            local ext = getFilenameType r[1]
            local tmpPath = folder + tmpPrefix + (seq as string) + ext
            while doesFileExist tmpPath do
            (
                seq += 1
                tmpPath = folder + tmpPrefix + (seq as string) + ext
            )
            seq += 1

            local ok = renameFile oldPath tmpPath
            if ok then
            (
                append tmpList #(r[1], tmpPath, r[2])
                format "[阶段1] % -> %\n" r[1] (baseName tmpPath)
            )
            else
            (
                failed += 1
                format "[阶段1失败] %\n" r[1]
            )
        )

        -- 阶段 2：临时名 -> 最终名
        local renameMap = #()
        for t in tmpList do
        (
            local finalPath = folder + t[3]
            if doesFileExist finalPath then
            (
                failed += 1
                renameFile t[2] (folder + t[1])
                format "[阶段2跳过] 目标已存在，已还原 %\n" t[1]
            )
            else
            (
                local ok = renameFile t[2] finalPath
                if ok then
                (
                    append renameMap #(t[1], t[3])
                    renamed += 1
                    format "[阶段2] % -> %\n" t[1] t[3]
                )
                else
                (
                    failed += 1
                    renameFile t[2] (folder + t[1])
                    format "[阶段2失败] % -> %（已还原）\n" t[1] t[3]
                )
            )
        )

        -- 同步场景位图路径
        local replaced = 0
        for b in collectBitmaps() do
        (
            local f = b.filename
            if f != undefined and f != "" do
            (
                local newBase = lookupPair renameMap (baseName f)
                if newBase != undefined do
                (
                    b.filename = folder + newBase
                    replaced += 1
                )
            )
        )

        theHold.Accept ("批量重命名贴图 x" + (renamed as string))
        #(renamed, replaced, matched, failed)
    )
    catch
    (
        theHold.Cancel()
        #(-1, 0, 0, 0)
    )
)


-- ====================== 面板 ======================

rollout TexTool "贴图诊断与批量重命名工具" width:600 height:700
(
    local gFolder = ""
    local gFiles = #()        -- 当前文件夹全部受支持文件（完整路径，已排序）
    local gSelFlags = #()     -- 与 gFiles 对齐的选择状态
    local gSufList = #()
    local gSceneNames = #()
    local gRows = #()
    local gAddCount = 0


    -- ---------- 第一步 ----------
    groupBox grp1 "第一步 · 场景诊断（只读，不改动任何内容）" pos:[12,8] width:576 height:150

    button btnScan "扫描场景位图" pos:[26,24] width:140 height:24
    label lblDiagStat "唯一 0 · 实例 0 · 缺失 0" pos:[176,28] width:398 height:18
    dotNetControl lstDiag "System.Windows.Forms.ListView" pos:[26,52] width:528 height:78
    label lblDiagHint "缺失置顶标红；[系统] 是 3ds Max 自带贴图（如 uv_checker），不需要改名。" pos:[26,134] width:528 height:14


    -- ---------- 第二步：选择文件 ----------
    groupBox grp2 "第二步 · 选择要改的文件（点击只加不减）" pos:[12,166] width:576 height:236

    button btnPick "选择贴图文件夹" pos:[26,182] width:112 height:22
    label lblFolder "未选择文件夹" pos:[144,186] width:410 height:18

    label lblSearch "搜索" pos:[26,206] width:36 height:18
    editText edtSearch "" pos:[64,204] width:330 height:22
    button btnClearKey "清空搜索" pos:[400,204] width:80 height:22

    -- 左侧按钮列：所有「取消」都只能从这里点
    button btnAll "全选" pos:[26,232] width:84 height:22
    button btnInvert "反选" pos:[26,256] width:84 height:22
    button btnUnselect "取消选中" pos:[26,280] width:84 height:22
    button btnClearSel "清空选择" pos:[26,304] width:84 height:22

    dotNetControl lstSel "System.Windows.Forms.ListView" pos:[118,232] width:436 height:92

    label lblSelInfo "已选 0 / 共 0" pos:[118,332] width:436 height:18

    button btnPreview "生成预览对照表" pos:[26,360] width:180 height:26
    label lblPrevHint "勾选=要改；点行也会加入，取消用左侧按钮" pos:[212,364] width:342 height:18

    -- 轮询选择状态：Ctrl/Shift 点选立刻反映到「已选」，并把误清的高亮补回来
    timer tmrSel "" pos:[558,384] width:20 height:14 interval:120 active:true


    -- ---------- 第三步：预览 ----------
    groupBox grp3 "第三步 · 预览对照表（执行只改这里的行）" pos:[12,410] width:576 height:278

    label lblPrefix "前缀" pos:[26,430] width:36 height:18
    editText edtPrefix "" pos:[64,426] width:150 height:22 text:"T_4249525_"
    label lblStart "起始序号" pos:[226,430] width:56 height:18
    spinner spnStart "" range:[1,99999,1] type:#integer fieldWidth:44 pos:[284,426] width:60 height:22
    label lblDigits "位数" pos:[352,430] width:34 height:18
    spinner spnDigits "" range:[1,6,3] type:#integer fieldWidth:38 pos:[388,426] width:56 height:22
    checkbox chkSuffix "加类型后缀" pos:[456,428] width:100 height:18 checked:true

    dotNetControl lstPreview "System.Windows.Forms.ListView" pos:[26,454] width:528 height:140

    label lblPrevInfo "尚未生成预览" pos:[26,600] width:400 height:18
    button btnApply "执行改名并同步场景" pos:[26,624] width:190 height:26
    label lblStatus "状态：就绪" pos:[226,628] width:328 height:18


    -- ---------- 内部工具 ----------
    fn setupList lv colNames colWidths withMulti withCheck =
    (
        local vw = dotNetClass "System.Windows.Forms.View"
        lv.View = vw.Details
        lv.FullRowSelect = true
        lv.GridLines = true
        lv.HideSelection = false
        lv.CheckBoxes = withCheck
        lv.HeaderStyle = (dotNetClass "System.Windows.Forms.ColumnHeaderStyle").Nonclickable
        lv.MultiSelect = withMulti
        lv.Columns.Clear()
        for i = 1 to colNames.count do
            lv.Columns.Add colNames[i] colWidths[i]
    )

    -- colorKind：0 正常 / 1 红（缺失）/ 2 灰
    fn addListItem lv vals colorKind =
    (
        local itm = dotNetObject "System.Windows.Forms.ListViewItem" vals[1]
        for i = 2 to vals.count do itm.SubItems.Add vals[i]
        if colorKind == 1 do
        (
            try ( itm.ForeColor = (dotNetClass "System.Drawing.Color").Red ) catch ()
        )
        if colorKind == 2 do
        (
            try ( itm.ForeColor = (dotNetClass "System.Drawing.Color").Gray ) catch ()
        )
        lv.Items.Add itm
        itm
    )

    -- 把列表当前的高亮行「并入」选择状态：只加不减。
    -- 这样单击/Shift/Ctrl 都不可能抹掉已经攒好的选择，取消只能靠左侧按钮。
    fn syncSel =
    (
        for i = 1 to lstSel.Items.Count do
        (
            local itm = lstSel.Items.Item[i - 1]
            local idx = findItem gFiles itm.Tag
            if idx > 0 and (itm.Selected == true) do gSelFlags[idx] = true
        )
    )

    fn selectedCount =
    (
        local n = 0
        for v in gSelFlags do ( if v do n += 1 )
        n
    )

    fn updateSelInfo =
    (
        lblSelInfo.text = ("已选 " + (selectedCount() as string) + " / 共 " + (gFiles.count as string) + "（显示 " + (lstSel.Items.Count as string) + "）")
    )

    -- 按搜索词重建选择列表（保留已有选择）
    fn rebuildSel =
    (
        lstSel.Items.Clear()
        if gFiles.count == 0 do return 0

        local key = edtSearch.text
        for i = 1 to gFiles.count do
        (
            local f = gFiles[i]
            local nm = baseName f
            if matchKey nm key do
            (
                local inScene = hasName gSceneNames nm
                local tag = "未引用"
                if inScene then tag = "已引用"
                local itm = addListItem lstSel #(nm, tag) 0
                itm.Tag = f
                try ( itm.Checked = gSelFlags[i] ) catch ()
                try ( itm.Selected = gSelFlags[i] ) catch ()
            )
        )
        updateSelInfo()
    )

    -- 生成预览
    fn makePreview =
    (
        syncSel()   -- 把尚未轮询到的点选先并入
        local selFiles = #()
        for i = 1 to gFiles.count do
        (
            if gSelFlags[i] do append selFiles gFiles[i]
        )

        lstPreview.Items.Clear()
        gRows = #()
        gAddCount = 0

        if selFiles.count == 0 then
        (
            lblPrevInfo.text = "未选择任何文件"
            return 0
        )

        local res = planRename gFolder selFiles edtPrefix.text (spnStart.value as integer) (spnDigits.value as integer) chkSuffix.checked gSufList gSceneNames
        gRows = res[1]
        gAddCount = res[2]

        for r in gRows do
            addListItem lstPreview #(r[1], r[2], r[3]) 0

        local extra = ""
        if gAddCount > 0 do extra = (" · 自动并入重名 " + (gAddCount as string) + " 个")
        lblPrevInfo.text = ("已选 " + (selFiles.count as string) + " · 实际改名 " + (gRows.count as string) + extra)
        return gRows.count
    )

    -- 选择一旦变化、且预览表已生成，就同步重算，避免表和选择对不上
    fn syncPreview =
    (
        if lstPreview.Items.Count > 0 and gFiles.count > 0 do makePreview()
    )

    fn clearAll =
    (
        gFiles = #()
        gSelFlags = #()
        gRows = #()
        lstSel.Items.Clear()
        lstPreview.Items.Clear()
        lblSelInfo.text = "已选 0 / 共 0"
        lblPrevInfo.text = "尚未生成预览"
    )


    -- ---------- 初始化 ----------
    on TexTool open do
    (
        setupList lstDiag #("文件", "实例") #(430, 92) false false
        setupList lstSel #("文件名", "场景引用") #(300, 108) true true
        setupList lstPreview #("原文件名", "新文件名", "状态") #(220, 240, 56) false false
    )


    -- ---------- 事件 ----------
    on btnScan pressed do
    (
        local res = scanDiag()
        lstDiag.Items.Clear()
        for r in res[1] do
        (
            local kind = 0
            local nmShow = "[存在] " + r[1]
            if r[4] == 1 then
            (
                kind = 2
                nmShow = "[系统] " + r[1]
            )
            else if r[3] == 1 then
            (
                kind = 1
                nmShow = "[缺失] " + r[1]
            )
            addListItem lstDiag #(nmShow, ("×" + (r[2] as string))) kind
        )
        local statTxt = ("唯一 " + (res[2] as string) + " · 实例 " + (res[3] as string) + " · 缺失 " + (res[4] as string))
        if res[5] > 0 do statTxt = statTxt + " · 系统 " + (res[5] as string)
        lblDiagStat.text = statTxt
        if res[4] > 0 then
            lblStatus.text = "状态：有缺失贴图，请先修复再改名"
        else
            lblStatus.text = "状态：诊断完成，缺失 0"
    )

    on btnPick pressed do
    (
        local p = getSavePath caption:"选择贴图文件夹"
        if p != undefined and p != "" do
        (
            local pp = p
            while pp.count > 1 and (pp[pp.count] == "\\" or pp[pp.count] == "/") do pp = substring pp 1 (pp.count - 1)
            gFolder = pp + "\\"
            lblFolder.text = shortPath gFolder 62

            gFiles = listFiles gFolder
            gSufList = buildSuffixList()
            gSceneNames = sceneNameList()

            local c = #()
            for i = 1 to gFiles.count do append c false
            gSelFlags = c

            edtSearch.text = ""
            rebuildSel()
            lstPreview.Items.Clear()
            lblPrevInfo.text = "尚未生成预览"
            lblStatus.text = ("状态：已载入 " + (gFiles.count as string) + " 个贴图，请选择要改的文件")
        )
    )

    -- 注意：editText 的 changed 事件会传入 1 个参数（新文本），
    -- 处理函数必须声明同名参数，否则报「参数计数错误」。
    on edtSearch changed newText do
    (
        if gFiles.count > 0 do
        (
            syncSel()
            rebuildSel()
        )
    )

    on btnClearKey pressed do
    (
        edtSearch.text = ""
        if gFiles.count > 0 do
        (
            syncSel()
            rebuildSel()
        )
    )

    on btnAll pressed do
    (
        if gFiles.count == 0 then
            messageBox "请先选择贴图文件夹。" title:"提示"
        else
        (
            syncSel()
            for i = 1 to lstSel.Items.Count do
            (
                local itm = lstSel.Items.Item[i - 1]
                local idx = findItem gFiles itm.Tag
                if idx > 0 do
                (
                    gSelFlags[idx] = true
                    try ( itm.Checked = true ) catch ()
                    try ( itm.Selected = true ) catch ()
                )
            )
            updateSelInfo()
            lblStatus.text = "状态：已全选当前显示的文件"
            syncPreview()
        )
    )

    on btnInvert pressed do
    (
        if gFiles.count == 0 then
            messageBox "请先选择贴图文件夹。" title:"提示"
        else
        (
            syncSel()
            for i = 1 to lstSel.Items.Count do
            (
                local itm = lstSel.Items.Item[i - 1]
                local idx = findItem gFiles itm.Tag
                if idx > 0 do
                (
                    gSelFlags[idx] = (not gSelFlags[idx])
                    try ( itm.Checked = gSelFlags[idx] ) catch ()
                    try ( itm.Selected = gSelFlags[idx] ) catch ()
                )
            )
            updateSelInfo()
            lblStatus.text = "状态：已反选当前显示的文件"
            syncPreview()
        )
    )

    -- 把当前高亮的行从选择里去掉（唯一的人工取消途径，除清空/反选外）
    on btnUnselect pressed do
    (
        if gFiles.count == 0 then
            messageBox "请先选择贴图文件夹。" title:"提示"
        else
        (
            syncSel()
            local n = 0
            for i = 1 to lstSel.Items.Count do
            (
                local itm = lstSel.Items.Item[i - 1]
                local idx = findItem gFiles itm.Tag
                if idx > 0 and (itm.Selected == true) do
                (
                    if gSelFlags[idx] do n += 1
                    gSelFlags[idx] = false
                    try ( itm.Checked = false ) catch ()
                    try ( itm.Selected = false ) catch ()
                )
            )
            rebuildSel()
            lblStatus.text = ("状态：已取消 " + (n as string) + " 项选中")
            syncPreview()
        )
    )

    on btnClearSel pressed do
    (
        if gFiles.count > 0 do
        (
            local c = #()
            for i = 1 to gFiles.count do append c false
            gSelFlags = c
            for i = 1 to lstSel.Items.Count do
            (
                try ( lstSel.Items.Item[i - 1].Checked = false ) catch ()
                try ( lstSel.Items.Item[i - 1].Selected = false ) catch ()
            )
            updateSelInfo()
            lblStatus.text = "状态：已清空选择"
            lstPreview.Items.Clear()
            gRows = #()
            lblPrevInfo.text = "尚未生成预览"
        )
    )

    -- 轮询：复选框=真值；高亮到的行（单击 / Shift / Ctrl）自动加入；「已选」实时刷新
    on tmrSel tick do
    (
        if gFiles.count > 0 and lstSel.Items.Count > 0 and lstSel.Items.Count <= 400 do
        (
            local changed = false
            for i = 1 to lstSel.Items.Count do
            (
                local itm = lstSel.Items.Item[i - 1]
                local idx = findItem gFiles itm.Tag
                if idx > 0 do
                (
                    local chk = (itm.Checked == true)
                    if chk != gSelFlags[idx] then
                    (
                        -- 用户点了复选框：状态跟着复选框走（取消勾选也会顺手退掉高亮，防止被重新加回）
                        gSelFlags[idx] = chk
                        changed = true
                        if not chk do try ( itm.Selected = false ) catch ()
                    )
                    else if (not chk) and (itm.Selected == true) then
                    (
                        -- 高亮但没勾选：视为「点行加入」
                        gSelFlags[idx] = true
                        try ( itm.Checked = true ) catch ()
                        changed = true
                    )
                )
            )
            if changed do
            (
                updateSelInfo()
                syncPreview()
            )
        )
    )

    on btnPreview pressed do
    (
        if gFiles.count == 0 then
            messageBox "请先选择贴图文件夹。" title:"提示"
        else
        (
            local n = makePreview()
            if n == 0 then
                messageBox "还没有选择要改的文件。请在第二步列表里点击选择（点击 / Shift / Ctrl 只会加入，不会取消）。" title:"提示"
            else
                lblStatus.text = "状态：预览已生成，核对后执行"
        )
    )

    on btnApply pressed do
    (
        if gRows.count == 0 then
            messageBox "请先生成预览对照表。" title:"提示"
        else
        (
            local go = queryBox (
                "即将重命名 " + (gRows.count as string) + " 个贴图（其中自动并入的重名文件 " + (gAddCount as string) + " 个）。\n" +
                "目标文件夹：" + gFolder + "\n\n" +
                "硬盘改名不可撤销，请确认已备份贴图文件夹和 Max 文件！\n是否继续？"
            ) title:"重要确认"

            if go do
            (
                local res = doRename gFolder gRows
                if res[1] < 0 then
                (
                    lblStatus.text = "状态：执行出错，场景改动已撤销"
                    messageBox "执行出错，已撤销场景改动，请查看侦听器。" title:"错误"
                )
                else if res[1] == 0 then
                (
                    lblStatus.text = "状态：未改名"
                    messageBox ("未执行任何改名。\n\n可匹配场景：" + (res[3] as string) + " 项\n详见侦听器日志。") title:"提示"
                )
                else
                (
                    lblStatus.text = ("状态：已改名 " + (res[1] as string) + "，场景同步 " + (res[2] as string))
                    messageBox (
                        "硬盘重命名成功：" + (res[1] as string) + " 个\n" +
                        "失败：" + (res[4] as string) + " 个\n" +
                        "场景贴图同步：" + (res[2] as string) + " 处\n" +
                        "可匹配场景：" + (res[3] as string) + " 项\n\n" +
                        "请检查贴图显示后保存 Max 文件。"
                    ) title:"执行完成"

                    clearAll()
                    lblStatus.text = "状态：已完成，请重新载入文件列表"
                )
            )
        )
    )
)

createDialog TexTool style:#(#style_titlebar, #style_sysmenu)
/*by-Vohor(烟花易冷)*/
