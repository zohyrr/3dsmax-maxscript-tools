-------------------------------------------------------------------------------
-- PNG 无效透明通道转 JPG 工具
-- 路线：MaxScript macroScript + rollout；图像编码走 dotNet System.Drawing
-- 流程：扫描场景位图 → Alpha 分类 → 勾选可转项 → 预览 → 确认执行
--
-- 分类口径（Alpha 0-255）：
--   #useful            有效透明（保留 PNG，不转）
--   #noChannel         无 Alpha 通道（可转 JPG）
--   #opaque            Alpha 全白不透明（可转 JPG）
--   #fullyTransparent  Alpha 全黑（可疑，不自动转）
--   #constantPartial   Alpha 固定中间值（可疑，不自动转）
-- 有效变化阈值：min < 254.5 且 max > 0.5 且 (max - min) > 0.5
-------------------------------------------------------------------------------

global P2J_Root = ""
global P2J_IndexReady = false
global P2J_AllFiles = #()


fn p2jNormalizePath p =
(
    if p == undefined or p == "" do return ""
    toLower (pathConfig.normalizePath p)
)


-- 是否 3ds Max 安装目录自带的系统贴图（如 uvwunwrap\uv_checker.png 棋盘格）
fn p2jIsSystemMap f =
(
    if f == undefined or f == "" then false
    else
    (
        local isSys = matchPattern f pattern:((getDir #maxroot) + "*")
        if stricmp (getFilenameFile f) "uv_checker" == 0 do isSys = true
        isSys
    )
)


fn p2jCollectDirIndex root result depth =
(
    if depth > 64 do return result
    try ( for f in getFiles (root + "*.*") do appendIfUnique result f ) catch ()
    try ( for d in getDirectories (root + "*") do p2jCollectDirIndex d result (depth + 1) ) catch ()
    result
)


-- 三级路径解析：原路径 → 场景目录及子目录 → 外部贴图路径
-- 返回 #(是否找到, 可读取完整路径, 说明)
fn p2jResolve storedPath =
(
    if storedPath == undefined or storedPath == "" do return #(false, "", "位图路径为空")
    if doesFileExist storedPath do return #(true, storedPath, "原始路径")

    local leaf = filenameFromPath storedPath
    local matches = #()
    if leaf != undefined and leaf != "" do
    (
        local sceneFile = maxFilePath
        if sceneFile != undefined and sceneFile != "" do
        (
            local sceneDir = getFilenamePath sceneFile
            if P2J_Root != sceneFile do
            (
                P2J_Root = sceneFile
                P2J_IndexReady = false
                P2J_AllFiles = #()
            )
            if not P2J_IndexReady do
            (
                p2jCollectDirIndex sceneDir P2J_AllFiles 0
                P2J_IndexReady = true
            )
            local key = toLower leaf
            for f in P2J_AllFiles where (toLower (filenameFromPath f)) == key do append matches f
        )
    )

    if matches.count == 1 do return #(true, matches[1], "场景目录解析")
    if matches.count > 1 do return #(false, "", "场景目录下找到 " + (matches.count as string) + " 个同名文件，无法判断")

    local resolved = ""
    try ( resolved = mapPaths.getFullFilePath storedPath ) catch ( resolved = "" )
    if resolved == undefined do resolved = ""
    if resolved == "" or not (doesFileExist resolved) do
    (
        try ( resolved = mapPaths.getFullFilePath leaf ) catch ( resolved = "" )
        if resolved == undefined do resolved = ""
    )
    if resolved != "" and doesFileExist resolved do return #(true, resolved, "外部贴图路径解析")

    #(false, "", "原始路径、场景目录、外部贴图路径均未找到")
)


-- 返回 #(读取成功, 分类, Alpha最小值, Alpha最大值, 说明)
fn p2jReadAlpha resolvedPath =
(
    local bi = undefined
    try ( bi = getBitmapInfo resolvedPath ) catch ( bi = undefined )
    if bi == undefined or bi.count < 9 do return #(false, #readFailed, 0.0, 0.0, "PNG 文件信息无法读取")
    if bi[9] != true do return #(true, #noChannel, 255.0, 255.0, "")

    local bmp = undefined
    try ( bmp = openBitmap resolvedPath ) catch ( bmp = undefined )
    if bmp == undefined do return #(false, #readFailed, 0.0, 0.0, "PNG 像素无法读取")

    local bw = 0
    local bh = 0
    try ( bw = bmp.width ) catch ( bw = 0 )
    try ( bh = bmp.height ) catch ( bh = 0 )
    if bw < 1 or bh < 1 do
    (
        try ( close bmp ) catch ()
        try ( free bmp ) catch ()
        return #(false, #readFailed, 0.0, 0.0, "PNG 尺寸无效")
    )

    local minA = 255.0
    local maxA = 0.0
    local useful = false
    local readOK = true

    try
    (
        for row = 0 to bh - 1 do
        (
            if not useful do
            (
                local rowPx = getPixels bmp [0, row] bw
                if rowPx == undefined or rowPx.count != bw do throw "扫描行读取失败"
                for px in rowPx do
                (
                    local av = px.alpha
                    if av < minA do minA = av
                    if av > maxA do maxA = av
                    if minA < 254.5 and maxA > 0.5 and (maxA - minA) > 0.5 do useful = true
                )
            )
        )
    )
    catch ( readOK = false )

    try ( close bmp ) catch ()
    try ( free bmp ) catch ()

    if not readOK do return #(false, #readFailed, minA, maxA, "PNG 透明通道像素扫描失败")
    if useful do return #(true, #useful, minA, maxA, "")
    if minA >= 254.5 do return #(true, #opaque, minA, maxA, "")
    if maxA <= 0.5 do return #(true, #fullyTransparent, minA, maxA, "")
    return #(true, #constantPartial, minA, maxA, "")
)


-- dotNet System.Drawing 转 JPEG；返回 #(成功, 错误说明)
fn p2jConvertPng pngPath jpgPath quality =
(
    local img = undefined
    local codec = undefined
    local result = #(false, "")
    try
    (
        img = (dotNetClass "System.Drawing.Image").FromFile pngPath
        local codecs = (dotNetClass "System.Drawing.Imaging.ImageCodecInfo").GetImageEncoders()
        for c in codecs do ( if c.MimeType == "image/jpeg" do codec = c )
        if codec == undefined do return #(false, "未找到 JPEG 编码器")

        local encClass = dotNetClass "System.Drawing.Imaging.Encoder"
        local qParam = dotNetObject "System.Drawing.Imaging.EncoderParameter" encClass.Quality (dotNetObject "System.Int64" quality)
        local encParams = dotNetObject "System.Drawing.Imaging.EncoderParameters" 1
        encParams.Param = #(qParam)
        img.Save jpgPath codec encParams
        result = #(true, "")
    )
    catch ( result = #(false, (getCurrentException())) )
    if img != undefined do try ( img.Dispose() ) catch ()
    result
)


fn p2jBackupPng pngPath backupDir =
(
    local leaf = filenameFromPath pngPath
    local dst = backupDir + "\\" + leaf
    try ( (dotNetClass "System.IO.Directory").CreateDirectory backupDir ) catch ()
    (dotNetClass "System.IO.File").Copy pngPath dst true
)


rollout p2jRoll "PNG 无效透明通道转 JPG" width:600 height:680
(
        local gRecords = #()      -- #(key, stored, resolved, leaf, refs#(), resolveRes#, alpha#())
        local gSelFlags = #()
        local gRows = #()

        -- ---------- 第一步：扫描 ----------
        groupBox grp1 "第一步 · 扫描场景 PNG 并检测透明通道（只读）" pos:[12, 8] width:576 height:170
        button btnScan "扫描场景位图" pos:[26, 24] width:140 height:24
        label lblStat "PNG 0 · 可转 0 · 有效透明 0 · 可疑 0 · 失败 0" pos:[176, 28] width:398 height:18
        dotNetControl lstMain "System.Windows.Forms.ListView" pos:[26, 52] width:528 height:92
        label lblHint "仅 [无通道]/[全白] 可转；有效透明、全黑、固定值保留 PNG。" pos:[26, 150] width:528 height:14

        -- ---------- 第二步：选项 ----------
        groupBox grp2 "第二步 · 转换选项" pos:[12, 186] width:576 height:84
        label lblQ "JPG 质量" pos:[26, 210] width:56 height:18
        spinner spnQuality "" range:[1, 100, 80] type:#integer fieldWidth:44 pos:[86, 206] width:60 height:22
        checkbox chkBackup "备份原 PNG 到 _png_backup" pos:[166, 208] width:240 height:18 checked:true
        button btnPreview "生成转换预览" pos:[26, 234] width:150 height:26
        label lblPrevHint "先勾选要转换的 PNG，再生成预览" pos:[190, 238] width:356 height:18

        -- ---------- 第三步：预览与执行 ----------
        groupBox grp3 "第三步 · 预览与执行" pos:[12, 282] width:576 height:378
        dotNetControl lstPreview "System.Windows.Forms.ListView" pos:[26, 298] width:528 height:180
        label lblPrevInfo "尚未生成预览" pos:[26, 486] width:400 height:18
        button btnApply "执行转换并同步场景" pos:[26, 510] width:190 height:26
        label lblStatus "状态：就绪" pos:[226, 514] width:328 height:18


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
            for i = 1 to colNames.count do lv.Columns.Add colNames[i] colWidths[i]
        )


        fn addListItem lv vals colorKind =
        (
            local itm = dotNetObject "System.Windows.Forms.ListViewItem" vals[1]
            for i = 2 to vals.count do itm.SubItems.Add vals[i]
            if colorKind == 1 do try ( itm.ForeColor = (dotNetClass "System.Drawing.Color").Red ) catch ()
            if colorKind == 2 do try ( itm.ForeColor = (dotNetClass "System.Drawing.Color").Gray ) catch ()
            lv.Items.Add itm
            itm
        )


        fn catConvertible cat = ( cat == #noChannel or cat == #opaque )

        fn catLabel cat =
        (
            if cat == #noChannel then "[无通道] 可转 JPG"
            else if cat == #opaque then "[全白] 可转 JPG"
            else if cat == #useful then "[有效透明] 保留 PNG"
            else if cat == #fullyTransparent then "[全黑] 可疑"
            else if cat == #constantPartial then "[固定值] 可疑"
            else "[读取失败]"
        )


        fn doScan =
        (
            gRecords = #()
            local bmps = getClassInstances BitmapTexture processAllAnimatables:true
            local seen = #()

            for b in bmps do
            (
                local stored = ""
                try ( stored = b.filename ) catch ( stored = "" )
                if stored != undefined and stored != "" and toLower(getFilenameType stored) == ".png" do
                (
                    local res = p2jResolve stored
                    local key = if res[1] then p2jNormalizePath res[2] else p2jNormalizePath stored
                    local idx = findItem seen key
                    if idx == 0 then
                    (
                        append seen key
                        local sys = (p2jIsSystemMap stored) or (p2jIsSystemMap res[2])
                    append gRecords #(key, stored, res[2], filenameFromPath stored, #(b), res, undefined, sys)
                    )
                    else append gRecords[idx][5] b
                )
            )

            local cachePath = #()
            local cacheAlpha = #()
            for rec in gRecords do
            (
                local ri = findItem cachePath rec[1]
                local alpha = undefined
                if ri > 0 then alpha = cacheAlpha[ri]
                else
                (
                    if rec[6][1] then alpha = p2jReadAlpha rec[3]
                    else alpha = #(false, #readFailed, 0.0, 0.0, rec[6][3])
                    append cachePath rec[1]
                    append cacheAlpha alpha
                )
                rec[7] = alpha
            )
        )


        fn updateStat =
        (
            local png = 0
            local ok = 0
            local useful = 0
            local sus = 0
            local fail = 0
            local sys = 0
            for rec in gRecords do
            (
                png += 1
                local a = rec[7]
                if rec[8] == true then sys += 1
                else if not a[1] then fail += 1
                else if catConvertible a[2] then ok += 1
                else if a[2] == #useful then useful += 1
                else sus += 1
            )
            lblStat.text = ("PNG " + (png as string) + " · 可转 " + (ok as string) + " · 有效透明 " + (useful as string) + " · 可疑 " + (sus as string) + " · 失败 " + (fail as string) + " · 系统 " + (sys as string))
        )


        fn rebuildMain =
        (
            lstMain.Items.Clear()
            gSelFlags = #()
            for i = 1 to gRecords.count do
            (
                local rec = gRecords[i]
                local a = rec[7]
                local isSys = rec[8] == true
                local allow = (catConvertible a[2]) and (not isSys)
                local range = (a[3] as string) + " - " + (a[4] as string)
                local kind = 0
                local label = catLabel a[2]
                if isSys then
                (
                    label = "[系统] 自带贴图"
                    kind = 2
                )
                else if not a[1] then kind = 1
                else if a[2] == #useful then kind = 2
                else if a[2] == #fullyTransparent or a[2] == #constantPartial then kind = 1

                local itm = addListItem lstMain #(rec[4], label, range, (rec[5].count as string)) kind
                itm.Tag = i
                try ( itm.Checked = allow ) catch ()
                append gSelFlags allow
            )
            updateStat()
        )


        fn syncFromCheck =
        (
            for i = 1 to lstMain.Items.Count do
            (
                local itm = lstMain.Items.Item[i - 1]
                local idx = itm.Tag
                if idx != undefined and idx > 0 do
                (
                    local rec = gRecords[idx]
                    local a = rec[7]
                    local isSys = rec[8] == true
                    gSelFlags[idx] = ((catConvertible a[2]) and (not isSys) and (itm.Checked == true))
                )
            )
        )


        -- ---------- 初始化 ----------
        on p2jRoll open do
        (
            setupList lstMain #("文件名", "分类", "Alpha 范围", "引用") #(232, 150, 96, 50) true true
            setupList lstPreview #("原 PNG", "新 JPG", "引用数", "说明") #(220, 220, 60, 72) false false
        )


        -- ---------- 事件 ----------
        on btnScan pressed do
        (
            doScan()
            rebuildMain()
            gRows = #()
            lstPreview.Items.Clear()
            lblPrevInfo.text = "尚未生成预览"
            lblStatus.text = "状态：扫描完成，勾选可转换的 PNG"
        )


        on btnPreview pressed do
        (
            if gRecords.count == 0 then
                messageBox "请先扫描场景位图。" title:"提示"
            else
            (
                syncFromCheck()
                gRows = #()
                lstPreview.Items.Clear()

                for i = 1 to gRecords.count do
                (
                    if gSelFlags[i] do
                    (
                        local rec = gRecords[i]
                        local a = rec[7]
                        if (catConvertible a[2]) and (rec[8] != true) do
                        (
                            local pngPath = rec[3]
                            local leaf = rec[4]
                            local jpgLeaf = (substring leaf 1 (leaf.count - 4)) + ".jpg"
                            local jpgPath = getFilenamePath pngPath + jpgLeaf
                            append gRows #(pngPath, jpgPath, rec[5].count, a[2])
                            addListItem lstPreview #(leaf, jpgLeaf, (rec[5].count as string), catLabel a[2]) 0
                        )
                    )
                )

                lblPrevInfo.text = ("待转换 " + (gRows.count as string) + " 个文件")
                if gRows.count == 0 then messageBox "没有勾选可转换的 PNG（仅无通道 / 全白可转）。" title:"提示"
                else lblStatus.text = "状态：预览已生成，核对后执行"
            )
        )


        on btnApply pressed do
        (
            if gRows.count == 0 then
                messageBox "请先生成转换预览。" title:"提示"
            else
            (
                local quality = spnQuality.value as integer
                local backupLine = if chkBackup.checked then "原 PNG 将先备份到 _png_backup 目录。" else "未勾选备份，原 PNG 仍保留在原位。"
                local go = queryBox (
                    "即将转换 " + (gRows.count as string) + " 个 PNG 为 JPG（质量 " + (quality as string) + "）。\n" +
                    "JPG 不含透明通道；仅转换预览表中的文件。\n\n" +
                    backupLine + "\n\n是否继续？"
                ) title:"重要确认"

                if go do
                (
                    theHold.Begin()
                    local done = 0
                    local failed = 0
                    local updated = 0
                    local failLines = #()
                    local backupRoot = if maxFilePath != undefined and maxFilePath != "" then maxFilePath + "_png_backup" else ""

                    for row in gRows do
                    (
                        local pngPath = row[1]
                        local jpgPath = row[2]
                        local ok = true
                        local err = ""

                        try
                        (
                            local bkDir = if backupRoot != "" then backupRoot else getFilenamePath pngPath + "_png_backup"
                            if chkBackup.checked do p2jBackupPng pngPath bkDir

                            local cv = p2jConvertPng pngPath jpgPath quality
                            if not cv[1] then
                            (
                                ok = false
                                err = cv[2]
                            )
                            else
                            (
                                local rec = undefined
                                for r in gRecords do ( if r[3] == pngPath do rec = r )
                                if rec != undefined then
                                (
                                    for b in rec[5] do try ( b.filename = jpgPath; updated += 1 ) catch ()
                                )
                            )
                        )
                        catch ( ok = false; err = getCurrentException() )

                        if ok then done += 1
                        else
                        (
                            failed += 1
                            append failLines (filenameFromPath pngPath + "：" + err)
                        )
                    )

                    if failed == 0 then theHold.Accept ("PNG 转 JPG x" + (done as string))
                    else theHold.Cancel()

                    local report = "转换成功：" + (done as string) + " 个\n失败：" + (failed as string) + " 个\n场景贴图同步：" + (updated as string) + " 处\n"
                    if failLines.count > 0 do
                    (
                        report += "\n失败明细：\n"
                        for f in failLines do report += "  " + f + "\n"
                    )
                    if failed > 0 do report += "\n场景改动已撤销；磁盘上已生成的 JPG 保留，可手动清理。"

                    lblStatus.text = ("状态：转换 " + (done as string) + " · 失败 " + (failed as string) + " · 引用同步 " + (updated as string))
                    messageBox report title:"执行完成"
                )
            )
        )
    )

createDialog p2jRoll style:#(#style_titlebar, #style_sysmenu)
