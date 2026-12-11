/*
    贴图诊断与批量重命名工具  ——  3ds Max 2022 (MAXScript 原生面板)

    v3.1 · 分步页面版（缺失判定改成会找文件）
    ---------------------------------------------------------------
    三页递进，一次只显示一页，可随时「上一步」回退：
        第 1 步  场景诊断（只读）  —— 扫描完成后才允许进入下一步
        第 2 步  选择要改的文件    —— 至少选中 1 个才允许进入下一步
        第 3 步  参数 / 预览 / 执行

    v2.2 修的两处：
        · 切页时把上一页控件整块挪到窗口外（不只是 visible=false）。只隐藏的话，
          列表控件的窗口仍留在原位，会把新页面的按钮和列表全挡住，
          表现就是「列表点不动、滚轮没反应、左边按钮全是废的」。
        · 去掉 120ms 轮询定时器，选择状态改成点击 / 按键时当场结算。

    v2.3 新增：
        · 选择表、预览表（连第 1 步诊断表一起）支持右键菜单复制到剪贴板。
          一行的各列用 Tab 分隔，可直接粘进 Excel；多行按换行分隔。
          选择表可复制完整路径，预览表可只复制「新文件名」列。
        · 右键复制的规则：右键点在选中行上 = 复制所有选中行；
          点在没选中的行上 = 只复制这一行，不会改动已有的选择。

    v2.5 的右键复制：
        · 菜单第一项「复制这个文件名」——右键点哪一行，就把那行的文件名拿走，
          只复制名字本身（例如 OBL_1389.png），不带别的列。
        · 想拿别的内容再说：「复制这个单元格」按你点的格取；「复制选中行（整行）」
          才是整行 Tab 分隔（给 Excel 用）；预览表另有「复制新文件名」。

    v2.4 改的是重名判定：
        · 以前只比对「完整文件名」，1.jpg 改成 2.jpg 时，磁盘上的 2.png 不算冲突；
        · 现在比对「不含扩展名的主名」，2.png 的主名也是 2，于是被一起并入并顺延：
          1.jpg -> 2.jpg、2.png -> 3.png、3.tga -> 4.tga ……
          改完文件夹里不会有任何两个文件主名相同（不管扩展名）。

    命名：前缀_序号_类型.扩展名；类型后缀默认不勾选（需要时手动勾）。
          序号只在「要改的项」之间连续分配。

    防重名：预览时检查目标名是否被其他文件占用，
            被占用的文件自动并入改名清单重新编号，直到没有冲突。
    防改名环：硬盘改名分两阶段（先 __tex_tmp_N 临时名，再改最终名），
              A->B、B->C 这类循环改名不会互相覆盖。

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

-- ====================== 贴图路径解析 ======================
-- max 文件里存的是绝对路径。贴图被挪到 maps\ 之后记录路径就失效了，
-- 但 Max 靠「工程目录 / 外部文件搜索路径」照样能找到并显示，
-- 所以判断缺失不能只看 doesFileExist(记录路径)，还要按文件名再找一遍。

fn addDir arr d =
(
    if d == undefined or d == "" do return()
    local dd = d
    while dd.count > 1 and ((dd[dd.count] == "\\") or (dd[dd.count] == "/")) do dd = substring dd 1 (dd.count - 1)
    if dd.count > 1 and (findItem arr dd == 0) do append arr dd
)

fn candidateDirs =
(
    local arr = #()
    local sd = ""
    try ( sd = maxFilePath ) catch ()
    if sd != undefined and sd != "" do
    (
        addDir arr sd
        addDir arr (sd + "maps")
        addDir arr (sd + "maps\\textures")
        addDir arr (sd + "textures")
        addDir arr (sd + "tex")
    )
    -- 上一级目录（场景常放在项目根下的子文件夹里，贴图放在根目录 maps 下）
    if sd != undefined and sd != "" do
    (
        local sd2 = sd
        while sd2.count > 1 and ((sd2[sd2.count] == "\\") or (sd2[sd2.count] == "/")) do sd2 = substring sd2 1 (sd2.count - 1)
        local par = ""
        try ( par = getFilenamePath sd2 ) catch ()
        if par != undefined and par != "" do
        (
            addDir arr par
            addDir arr (par + "maps")
        )
    )
    -- 场景里已经有能打开的贴图时，它们所在目录最可能就是别的贴图该在的地方
    try
    (
        for b in (collectBitmaps()) do
        (
            local bf = b.filename
            if bf != undefined and bf != "" and (doesFileExist bf) do addDir arr (getFilenamePath bf)
        )
    )
    catch ()
    try ( addDir arr (pathConfig.getCurrentProjectFolderPath()) ) catch ()
    try ( addDir arr ((pathConfig.getCurrentProjectFolderPath()) + "\\maps") ) catch ()
    try
    (
        for i = 1 to (mapPaths.count()) do addDir arr (mapPaths.get i)
    )
    catch ()
    try ( addDir arr (getDir #image) ) catch ()
    arr
)

fn resolveByName f dirs =
(
    if f == undefined or f == "" do return undefined
    local nm = filenameFromPath f
    if nm == undefined or nm == "" do return undefined
    for d in dirs do
    (
        local p = d + "\\" + nm
        if doesFileExist p do return p
    )
    undefined
)

fn scanImages dir depth idx =
(
    if dir == undefined or dir == "" do return idx
    if depth > 3 do return idx
    if idx.count > 20000 do return idx
    for e in extList do
    (
        local fs = #()
        try ( fs = getFiles (dir + "*." + e) ) catch ()
        for f in fs do append idx #((toLower (filenameFromPath f)), f)
    )
    local subs = #()
    try ( subs = getDirectories (dir + "*") ) catch ()
    for s in subs do scanImages s (depth + 1) idx
    idx
)

fn dirLeaf p =
(
    local dd = getFilenamePath p
    while dd.count > 1 and ((dd[dd.count] == "\\") or (dd[dd.count] == "/")) do dd = substring dd 1 (dd.count - 1)
    local leaf = filenameFromPath dd
    if leaf == undefined or leaf == "" then dd else leaf
)

-- 返回 #(数据行, 唯一文件数, 位图实例数, 缺失唯一数, 系统贴图数, 已找到唯一数)
-- 数据行 = #(文件名, 实例数, 类型, 位置说明)
-- 类型 0=路径有效 1=真缺失 2=系统贴图 3=记录路径失效但文件在别处找到了
fn scanDiag =
(
    local bmps = collectBitmaps()
    local dirs = candidateDirs()
    local idxNames = #()
    local idxPaths = #()
    local idxBuilt = false

    local names = #()
    local counts = #()
    local kinds = #()
    local locNotes = #()
    local missUnique = 0
    local sysUnique = 0
    local foundUnique = 0

    for b in bmps do
    (
        local f = b.filename
        local nm = ""
        local kind = 0
        local locNote = ""

        if f == undefined or f == "" then
        (
            nm = "(空文件名)"
            kind = 1
            locNote = "没有文件名"
        )
        else
        (
            nm = baseName f
            if isSystemMap f then kind = 2
            else if doesFileExist f then kind = 0
            else
            (
                local rp = resolveByName f dirs
                if rp == undefined do
                (
                    if not idxBuilt do
                    (
                        local roots = #()
                        addDir roots maxFilePath
                        if maxFilePath != "" do
                        (
                            local sd3 = maxFilePath
                            while sd3.count > 1 and ((sd3[sd3.count] == "\\") or (sd3[sd3.count] == "/")) do sd3 = substring sd3 1 (sd3.count - 1)
                            local par3 = ""
                            try ( par3 = getFilenamePath sd3 ) catch ()
                            addDir roots par3
                        )
                        local got = #()
                        for r in roots do got = scanImages r 0 got
                        for e in got do
                        (
                            append idxNames e[1]
                            append idxPaths e[2]
                        )
                        idxBuilt = true
                    )
                    local k = findItem idxNames (toLower (filenameFromPath f))
                    if k > 0 do rp = idxPaths[k]
                )
                if rp != undefined then
                (
                    kind = 3
                    locNote = ("在 " + (dirLeaf rp) + " 里找到")
                )
                else
                (
                    kind = 1
                    locNote = "路径失效，搜索目录里也没有"
                )
            )
        )

        local p = findItem names nm
        if p == 0 then
        (
            append names nm
            append counts 1
            append kinds kind
            append locNotes locNote
            if kind == 1 do missUnique += 1
            if kind == 2 do sysUnique += 1
            if kind == 3 do foundUnique += 1
        )
        else
        (
            counts[p] = counts[p] + 1
            if kind == 1 then kinds[p] = 1
            else if (kind == 3) and (kinds[p] == 0) then kinds[p] = 3
            if (locNotes[p] == "") and (locNote != "") do locNotes[p] = locNote
        )
    )

    local missNames = #()
    local foundNames = #()
    local okNames = #()
    local sysNames = #()
    for i = 1 to names.count do
    (
        local k = kinds[i]
        if k == 2 then append sysNames names[i]
        else if k == 1 then append missNames names[i]
        else if k == 3 then append foundNames names[i]
        else append okNames names[i]
    )
    sort missNames
    sort foundNames
    sort okNames
    sort sysNames

    local rows = #()
    for nm in missNames do
    (
        local i = findItem names nm
        append rows #(nm, counts[i], 1, locNotes[i])
    )
    for nm in foundNames do
    (
        local i = findItem names nm
        append rows #(nm, counts[i], 3, locNotes[i])
    )
    for nm in okNames do
    (
        local i = findItem names nm
        append rows #(nm, counts[i], 0, "路径有效")
    )
    for nm in sysNames do
    (
        local i = findItem names nm
        append rows #(nm, counts[i], 2, "3ds Max 自带贴图")
    )

    #(rows, names.count, bmps.count, missUnique, sysUnique, foundUnique)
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

-- 按「待改集合」生成映射，并把「重名」的外部文件自动并入集合。
-- 重名按「不含扩展名的主名」判断，跨格式也算：1.jpg 要改成 2.jpg 时，
-- 2.png 的主名也是 2，于是 2.png 一起被并入、顺延成 3.png，以此类推，
-- 保证改完之后文件夹里没有任何两个文件主名相同。
-- 返回 #(全部行, 自动并入数, 集合总数)；全部行 = #(旧名, 新名, 引用标记)
fn planRename folder startFiles prefix startNo digits useSuffix sufList sceneNames =
(
    local files = #()
    local fileLows = #()
    for f in startFiles do append files f
    sort files
    for f in files do append fileLows (toLower f)

    -- 文件夹里现有的全部贴图：用来查跨格式重名
    local diskAll = listFiles folder
    local diskLows = #()
    local diskBaseLows = #()
    for d in diskAll do
    (
        append diskLows (toLower d)
        append diskBaseLows (toLower (getFilenameFile d))
    )

    local rows = #()
    local added = 0
    local changed = true
    local pass = 0

    while changed and pass < 500 do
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

        -- 冲突检查：目标主名和磁盘上任何文件的主名相同（不管扩展名），
        -- 且那个文件不在这批待改名里，就把它并进来，下一轮它拿下一个序号。
        for r in rows do
        (
            local dstBaseLow = toLower (getFilenameFile r[2])
            local srcLow = toLower (folder + r[1])
            local kb = findItem diskBaseLows dstBaseLow
            if kb > 0 do
            (
                for k = kb to diskAll.count do
                (
                    if diskBaseLows[k] == dstBaseLow do
                    (
                        local dLow = diskLows[k]
                        if (dLow != srcLow) and (findItem fileLows dLow == 0) do
                        (
                            append files diskAll[k]
                            append fileLows dLow
                            added += 1
                            changed = true
                        )
                    )
                )
            )
        )

        if changed do
        (
            sort files
            fileLows = #()
            for f in files do append fileLows (toLower f)
        )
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

rollout TexTool "贴图诊断与批量重命名工具" width:600 height:560
(
    local gFolder = ""
    local gFiles = #()        -- 当前文件夹全部受支持文件（完整路径，已排序）
    local gSelFlags = #()     -- 与 gFiles 对齐的选择状态
    local gSufList = #()
    local gSceneNames = #()
    local gRows = #()
    local gAddCount = 0
    local gPage = 1           -- 当前页：1 / 2 / 3
    local gScanned = false    -- 第一步是否已完成
    local pg1 = #()           -- 各页控件集合（切页时整页挪走/还原）
    local pg2 = #()
    local pg3 = #()
    local gPos1 = #()         -- 各页控件在 open 时记录的原始位置
    local gPos2 = #()
    local gPos3 = #()
    local gMenuList = #()       -- 右键菜单（存引用，防止被回收）
    local gMenuRow = undefined  -- 右键弹出时鼠标底下那一行
    local gMenuWhich = 0        -- 右键发生在哪张表：1 诊断 / 2 选择 / 3 预览
    local gMenuCell = 0         -- 右键落在第几列（0 起）


    -- ---------- 顶部步骤条（常驻） ----------
    label lblStepTitle "第 1 步 / 共 3 步 · 场景诊断" pos:[24,14] width:330 height:18
    label lblStepTip "只读扫描，不改动任何内容" pos:[356,14] width:220 height:18


    -- ---------- 第 1 页：诊断 ----------
    groupBox grp1 "第一步 · 场景诊断（只读，不改动任何内容）" pos:[12,44] width:576 height:436
    button btnScan "扫描场景位图" pos:[26,68] width:140 height:24
    label lblDiagStat "唯一 0 · 实例 0 · 缺失 0" pos:[176,72] width:398 height:18
    dotNetControl lstDiag "System.Windows.Forms.ListView" pos:[26,100] width:528 height:300
    label lblDiagHint "红=记录路径失效且搜索目录里也没有；[已找到]=旧路径失效但文件在工程里；[系统] 是 Max 自带贴图。" pos:[26,410] width:528 height:18
    label lblDiagNext "扫描完成后，点右下角「下一步 →」继续。" pos:[26,432] width:528 height:18


    -- ---------- 第 2 页：选择文件 ----------
    groupBox grp2 "第二步 · 选择要改的文件（点击只加不减）" pos:[12,44] width:576 height:436
    button btnPick "选择贴图文件夹" pos:[26,68] width:112 height:22
    label lblFolder "未选择文件夹" pos:[144,72] width:400 height:18

    label lblSearch "搜索" pos:[26,100] width:36 height:18
    editText edtSearch "" pos:[64,98] width:330 height:22
    button btnClearKey "清空搜索" pos:[400,98] width:80 height:22

    -- 左侧按钮列：所有「取消」都只能从这里点
    button btnAll "全选" pos:[26,128] width:84 height:22
    button btnInvert "反选" pos:[26,152] width:84 height:22
    button btnUnselect "取消选中" pos:[26,176] width:84 height:22
    button btnClearSel "清空选择" pos:[26,200] width:84 height:22

    dotNetControl lstSel "System.Windows.Forms.ListView" pos:[118,128] width:436 height:280
    label lblSelInfo "已选 0 / 共 0" pos:[118,414] width:436 height:18


    -- ---------- 第 3 页：参数与预览 ----------
    groupBox grp3 "第三步 · 参数与预览（执行只改这里的行）" pos:[12,44] width:576 height:436

    label lblPrefix "前缀" pos:[26,68] width:36 height:18
    editText edtPrefix "" pos:[64,64] width:150 height:22 text:"T_4249525_"
    label lblStart "起始序号" pos:[226,68] width:56 height:18
    spinner spnStart "" range:[1,99999,1] type:#integer fieldWidth:44 pos:[284,64] width:60 height:22
    label lblDigits "位数" pos:[352,68] width:34 height:18
    spinner spnDigits "" range:[1,6,3] type:#integer fieldWidth:38 pos:[388,64] width:56 height:22
    checkbox chkSuffix "加类型后缀" pos:[456,66] width:110 height:18 checked:false

    button btnPreview "重新生成预览" pos:[26,96] width:150 height:26
    label lblPrevHint "改参数会自动重算；执行只改这张表里的行" pos:[186,100] width:368 height:18

    dotNetControl lstPreview "System.Windows.Forms.ListView" pos:[26,130] width:528 height:270
    label lblPrevInfo "尚未生成预览" pos:[26,408] width:400 height:18

    button btnApply "执行改名并同步场景" pos:[26,434] width:190 height:26
    label lblStatus "状态：就绪" pos:[226,438] width:310 height:18


    -- ---------- 底部导航（常驻） ----------
    button btnBack "← 上一步" pos:[26,500] width:120 height:30
    button btnNext "下一步 →" pos:[454,500] width:120 height:30
    label lblNavTip "请先点「扫描场景位图」" pos:[160,507] width:280 height:18

    -- 说明：v2.2 去掉了 120ms 轮询定时器，改成列表点击/按键时当场结算，
    --       后台不再周期性遍历 184 行，界面不会因为轮询而发卡。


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
        if colorKind == 3 do
        (
            try ( itm.ForeColor = (dotNetClass "System.Drawing.Color").DarkOrange ) catch ()
        )
        lv.Items.Add itm
        itm
    )
    -- ================= 右键菜单：复制到剪贴板 =================

    -- 取某一格的文字：ci 从 0 开始（0 = 第一列，也就是文件名）
    fn cellText itm ci =
    (
        if ci <= 0 then (itm.Text)
        else if itm.SubItems.Count > ci then (itm.SubItems.Item[ci].Text)
        else ("")
    )

    -- 去掉诊断表里的 [系统] / [缺失] / [存在] 前缀，别的前缀不动
    fn stripMark txt =
    (
        local n = txt.count
        if n < 6 do return txt
        if (substring txt 1 1) != "[" do return txt
        local rb = findString txt "]"
        if rb == undefined do return txt
        if rb > 5 do return txt
        local mk = substring txt 2 (rb - 2)
        if mk != "系统" and mk != "缺失" and mk != "存在" and mk != "已找到" do return txt
        substring txt (rb + 2) (n - rb - 1)
    )

    -- 单行转文本：
    --   md 1 = 整行（列用 Tab 分隔）
    --   md 2 = 右键点的那一格
    --   md 3 = Tag 里存的完整路径
    --   md 4 = 第二列（预览表的新文件名）
    --   md 5 = 第一列（文件名，去掉 [系统] 之类标记）
    fn rowToText md itm =
    (
        if md == 2 then (cellText itm gMenuCell)
        else if md == 3 then ( if itm.Tag == undefined then (itm.Text) else (itm.Tag as string) )
        else if md == 4 then (cellText itm 1)
        else if md == 5 then (stripMark itm.Text)
        else
        (
            local s = itm.Text
            for i = 1 to (itm.SubItems.Count - 1) do s = s + "\t" + itm.SubItems.Item[i].Text
            s
        )
    )

    -- 鼠标横坐标落在第几列（0 起）
    fn colAt lv px =
    (
        local acc = 0
        local res = 0
        local n = lv.Columns.Count
        for i = 0 to (n - 1) do
        (
            local w = lv.Columns.Item[i].Width
            if px >= acc and px < (acc + w) do res = i
            acc += w
        )
        res
    )

    -- scope：one=右键那一行（多选时取选中的）/ sel=选中行 / all=全部
    fn collectRows lv which scope =
    (
        local arr = #()
        if scope == "all" do
        (
            for i = 0 to (lv.Items.Count - 1) do append arr (lv.Items.Item[i])
            return arr
        )

        local hasRow = ((gMenuWhich == which) and (gMenuRow != undefined))
        if hasRow do
        (
            if scope == "one" do
            (
                if (gMenuRow.Selected == true) and (lv.SelectedItems.Count > 1) then
                (
                    for i = 0 to (lv.SelectedItems.Count - 1) do append arr (lv.SelectedItems.Item[i])
                )
                else append arr gMenuRow
                return arr
            )
            if (gMenuRow.Selected == false) do
            (
                append arr gMenuRow
                return arr
            )
        )
        for i = 0 to (lv.SelectedItems.Count - 1) do append arr (lv.SelectedItems.Item[i])
        arr
    )

    fn rowsToText arr md =
    (
        local s = ""
        for i = 1 to arr.count do
        (
            s = s + (rowToText md arr[i])
            if i < arr.count do s = s + "\r\n"
        )
        s
    )

    fn putClipboard txt =
    (
        try ( (dotNetClass "System.Windows.Forms.Clipboard").SetText txt; true )
        catch ( false )
    )

    -- 菜单项被点：Tag 形如 "one|5" =（范围 | 复制什么）
    fn doCopy lv which s =
    (
        local parts = filterString ((s.Tag as string)) "|"
        if parts.count < 2 do return()
        local scope = parts[1]
        local md = parts[2] as integer

        local arr = collectRows lv which scope
        if arr.count == 0 then
            lblNavTip.text = "没有可复制的行"
        else if (putClipboard (rowsToText arr md)) then
        (
            if arr.count == 1 then
            (
                local one = rowToText md arr[1]
                if one.count > 40 do one = substring one 1 40
                lblNavTip.text = ("已复制：" + one)
            )
            else
                lblNavTip.text = ("已复制 " + (arr.count as string) + " 行到剪贴板")
        )
        else
            lblNavTip.text = "复制失败：剪贴板不可用"
    )

    -- 记住右键落在哪一行、哪一列（不改动选择）
    fn markMenuRow lv which =
    (
        gMenuRow = undefined
        gMenuWhich = which
        gMenuCell = 0
        try
        (
            local p = lv.PointToClient (dotNetClass "System.Windows.Forms.Cursor").Position
            local itm = lv.GetItemAt p.X p.Y
            if itm != undefined do
            (
                gMenuRow = itm
                gMenuCell = colAt lv p.X
            )
        )
        catch ()
    )

    fn buildMenu lv specs clickFn openFn =
    (
        local cms = dotNetObject "System.Windows.Forms.ContextMenuStrip"
        for sp in specs do
        (
            if sp[1] == "-" then
                cms.Items.Add (dotNetObject "System.Windows.Forms.ToolStripSeparator")
            else
            (
                local mi = dotNetObject "System.Windows.Forms.ToolStripMenuItem" sp[1]
                mi.Tag = sp[2]
                cms.Items.Add mi
                dotNet.addEventHandler mi "Click" clickFn
            )
        )
        dotNet.addEventHandler cms "Opening" openFn
        lv.ContextMenuStrip = cms
        append gMenuList cms
    )

    fn onCopyDiag s e = ( doCopy lstDiag 1 s )
    fn onCopySel s e = ( doCopy lstSel 2 s )
    fn onCopyPrev s e = ( doCopy lstPreview 3 s )
    fn onOpenDiag s e = ( markMenuRow lstDiag 1 )
    fn onOpenSel s e = ( markMenuRow lstSel 2 )
    fn onOpenPrev s e = ( markMenuRow lstPreview 3 )

    -- 把列表当前的高亮/勾选状态「并入」选择状态：只加不减。
    -- 单击 / Shift / Ctrl 都只加选；取消只能靠左侧按钮或手动取消勾选。
    -- 返回 true 表示选择有变化，调用方据此刷新「已选」和预览。
    fn syncSel =
    (
        if gFiles.count == 0 or lstSel.Items.Count == 0 do return false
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
                    -- 用户自己点了复选框：以复选框为准
                    gSelFlags[idx] = chk
                    changed = true
                    if not chk do try ( itm.Selected = false ) catch ()
                )
                else if (not chk) and (itm.Selected == true) then
                (
                    -- 只有高亮没有勾选：视为「点行加选」
                    gSelFlags[idx] = true
                    try ( itm.Checked = true ) catch ()
                    changed = true
                )
            )
        )
        changed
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
        syncSel()   -- 把还没结算的点选先并入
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
        if gAddCount > 0 do extra = (" · 重名顺延并入 " + (gAddCount as string) + " 个（含不同格式）")
        lblPrevInfo.text = ("已选 " + (selFiles.count as string) + " · 实际改名 " + (gRows.count as string) + extra)
        gRows.count
    )

    -- 选择或参数一旦变化、且预览表已生成，就同步重算，避免表和实际对不上
    fn syncPreview =
    (
        if lstPreview.Items.Count > 0 and gFiles.count > 0 do makePreview()
    )

    fn clearAll =
    (
        gFiles = #()
        gSelFlags = #()
        gRows = #()
        gAddCount = 0
        lstSel.Items.Clear()
        lstPreview.Items.Clear()
        lblSelInfo.text = "已选 0 / 共 0"
        lblPrevInfo.text = "尚未生成预览"
    )

    -- 底部导航状态：上一步是否可用、下一步是否可用、中间提示语
    fn updateNav =
    (
        btnBack.enabled = (gPage > 1)
        btnNext.visible = (gPage < 3)
        if gPage == 1 then
        (
            btnNext.enabled = gScanned
            if gScanned then lblNavTip.text = "诊断完成，可以进入下一步"
            else lblNavTip.text = "请先点「扫描场景位图」"
        )
        else if gPage == 2 then
        (
            local n = selectedCount()
            btnNext.enabled = (n > 0)
            if n > 0 then lblNavTip.text = ("已选 " + (n as string) + " 个，可以进入下一步")
            else lblNavTip.text = "至少选中 1 个文件"
        )
        else
            lblNavTip.text = "在这一页核对预览并执行"
    )

    -- 隐藏一页时，把该页控件整体挪到窗口外，再隐藏。
    -- 只写 visible=false 是不够的：dotNet 控件（列表）的宿主窗口仍留在原位，
    -- 会把后面这一页的按钮、列表全部挡住——看着正常，点不动、滚轮也没反应。
    fn parkPage arr poss showIt =
    (
        for i = 1 to arr.count do
        (
            local c = arr[i]
            local p = poss[i]
            if showIt then
            (
                c.pos = p
                try ( c.visible = true ) catch ()
                try ( c.enabled = true ) catch ()
            )
            else
            (
                c.pos = [p.x, (p.y + 4000)]
                try ( c.visible = false ) catch ()
            )
        )
    )

    -- 切换页面：一次只显示一页
    fn applyPage n =
    (
        gPage = n
        parkPage pg1 gPos1 (n == 1)
        parkPage pg2 gPos2 (n == 2)
        parkPage pg3 gPos3 (n == 3)

        if n == 1 do
        (
            lblStepTitle.text = "第 1 步 / 共 3 步 · 场景诊断"
            lblStepTip.text = "只读扫描，不改动任何内容"
        )
        if n == 2 do
        (
            lblStepTitle.text = "第 2 步 / 共 3 步 · 选择文件"
            lblStepTip.text = "点击 / Shift / Ctrl 只加不减"
        )
        if n == 3 do
        (
            lblStepTitle.text = "第 3 步 / 共 3 步 · 参数与预览"
            lblStepTip.text = "核对预览表后再执行"
        )
        updateNav()
    )


    -- ---------- 初始化 ----------
    on TexTool open do
    (
        -- 分页控件清单（控件都声明完后才能绑定）
        pg1 = #(grp1, btnScan, lblDiagStat, lstDiag, lblDiagHint, lblDiagNext)
        pg2 = #(grp2, btnPick, lblFolder, lblSearch, edtSearch, btnClearKey, btnAll, btnInvert, btnUnselect, btnClearSel, lstSel, lblSelInfo)
        pg3 = #(grp3, lblPrefix, edtPrefix, lblStart, spnStart, lblDigits, spnDigits, chkSuffix, btnPreview, lblPrevHint, lstPreview, lblPrevInfo, btnApply, lblStatus)

        setupList lstDiag #("文件", "实例", "情况") #(288, 56, 178) false false
        setupList lstSel #("文件名", "场景引用") #(300, 108) true true
        setupList lstPreview #("原文件名", "新文件名", "状态") #(206, 230, 84) true false

        -- 三张表的右键复制菜单（第一条就是「复制这个文件名」，点一下就拿名字）
        buildMenu lstDiag #(#("复制这个文件名", "one|5"), #("复制这个单元格", "one|2"), #("-", ""), #("复制选中行（整行）", "sel|1"), #("复制全部行", "all|1")) onCopyDiag onOpenDiag
        buildMenu lstSel #(#("复制这个文件名", "one|5"), #("复制这个单元格", "one|2"), #("-", ""), #("复制选中行（整行）", "sel|1"), #("复制全部行", "all|1"), #("-", ""), #("复制完整路径", "one|3"), #("复制全部完整路径", "all|3")) onCopySel onOpenSel
        buildMenu lstPreview #(#("复制原文件名", "one|5"), #("复制新文件名", "one|4"), #("复制这个单元格", "one|2"), #("-", ""), #("复制选中行（整行）", "sel|1"), #("复制全部行", "all|1")) onCopyPrev onOpenPrev
        -- 记录各页控件原始位置：切页时靠它还原或挪到窗外
        gPos1 = for c in pg1 collect c.pos
        gPos2 = for c in pg2 collect c.pos
        gPos3 = for c in pg3 collect c.pos

        applyPage 1
    )


    -- ---------- 导航 ----------
    on btnNext pressed do
    (
        if gPage == 1 then
        (
            if gScanned then applyPage 2
            else messageBox "请先扫描场景位图。" title:"提示"
        )
        else if gPage == 2 then
        (
            syncSel()
            updateSelInfo()
            if selectedCount() == 0 then
                messageBox "还没有选择要改的文件。请在列表里点击选择（点击 / Shift / Ctrl 只会加入，不会取消）。" title:"提示"
            else
            (
                applyPage 3
                local n = makePreview()
                if n == 0 do lblStatus.text = "状态：没有可改的行"
            )
        )
    )

    on btnBack pressed do
    (
        if gPage > 1 do applyPage (gPage - 1)
    )


    -- ---------- 第 1 页 ----------
    on btnScan pressed do
    (
        local res = scanDiag()
        lstDiag.Items.Clear()
        for r in res[1] do
        (
            local kind = 0
            local nmShow = "[存在] " + r[1]
            if r[3] == 2 then
            (
                kind = 2
                nmShow = "[系统] " + r[1]
            )
            else if r[3] == 1 then
            (
                kind = 1
                nmShow = "[缺失] " + r[1]
            )
            else if r[3] == 3 then
            (
                kind = 3
                nmShow = "[已找到] " + r[1]
            )
            addListItem lstDiag #(nmShow, ("×" + (r[2] as string)), r[4]) kind
        )

        local statTxt = ("唯一 " + (res[2] as string) + " · 实例 " + (res[3] as string) + " · 缺失 " + (res[4] as string))
        if res[6] > 0 do statTxt = statTxt + " · 已找到 " + (res[6] as string)
        if res[5] > 0 do statTxt = statTxt + " · 系统 " + (res[5] as string)
        lblDiagStat.text = statTxt

        gScanned = true
        local tail = ""
        if res[4] > 0 then
            tail = ("其中真缺失 " + (res[4] as string) + " 个，建议先修好再改名。")
        else
        (
            tail = "缺失 0。"
            if res[6] > 0 do tail = ("记录路径失效 " + (res[6] as string) + " 个，但文件都在，不影响改名。")
        )
        lblDiagNext.text = ("已扫描：" + (res[2] as string) + " 个唯一贴图，" + tail + "可继续「下一步」。")
        updateNav()
    )

    -- ---------- 第 2 页 ----------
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
            gRows = #()
            lblPrevInfo.text = "尚未生成预览"
            lblStatus.text = ("状态：已载入 " + (gFiles.count as string) + " 个贴图，请选择要改的文件")
            updateNav()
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
            updateNav()
        )
    )

    on btnClearKey pressed do
    (
        edtSearch.text = ""
        if gFiles.count > 0 do
        (
            syncSel()
            rebuildSel()
            updateNav()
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
            updateNav()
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
            updateNav()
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
            updateNav()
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
            updateNav()
        )
    )

    -- 点选当场结算（单击 / Shift / Ctrl / 勾选框），不再依赖后台轮询
    -- 只认左键：右键是弹复制菜单，不能顺手把那一行加进选择
    on lstSel MouseUp arg do
    (
        local isLeft = false
        try ( isLeft = (arg.Button == (dotNetClass "System.Windows.Forms.MouseButtons").Left) ) catch ()
        if gPage == 2 and isLeft do
        (
            if (syncSel()) do
            (
                updateSelInfo()
                updateNav()
                syncPreview()
            )
        )
    )

    -- 键盘上下移动高亮也当场结算
    on lstSel KeyUp arg do
    (
        if gPage == 2 do
        (
            if (syncSel()) do
            (
                updateSelInfo()
                updateNav()
                syncPreview()
            )
        )
    )

    -- ---------- 第 3 页 ----------
    -- 参数变化自动重算预览（避免表里还是旧前缀/旧序号）
    on edtPrefix changed newText do ( if gPage == 3 do syncPreview() )
    on spnStart changed val do ( if gPage == 3 do syncPreview() )
    on spnDigits changed val do ( if gPage == 3 do syncPreview() )
    on chkSuffix changed state do ( if gPage == 3 do syncPreview() )

    on btnPreview pressed do
    (
        if gFiles.count == 0 then
            messageBox "请先回到第 2 步选择贴图文件夹。" title:"提示"
        else
        (
            local n = makePreview()
            if n == 0 then
                messageBox "还没有选择要改的文件。请回到第 2 步在列表里点击选择。" title:"提示"
            else
                lblStatus.text = "状态：预览已重新生成，核对后执行"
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
                    gScanned = false
                    applyPage 1
                    lblStatus.text = "状态：已完成，请回到第 2 步重新载入文件夹"
                )
            )
        )
    )
)

createDialog TexTool style:#(#style_titlebar, #style_sysmenu)
/*by-zohyrr(烟花易冷)*/
