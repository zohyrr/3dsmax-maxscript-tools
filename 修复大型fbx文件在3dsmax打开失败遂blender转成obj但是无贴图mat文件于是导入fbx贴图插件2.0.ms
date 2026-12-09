-- =========================================================
-- 倾斜摄影 OBJ 导入后：批量挂贴图（带路径选择界面）
-- 兼容：物理材质 / 标准材质
-- 用法：运行脚本 -> 会弹出小面板 -> 选文件夹 -> 选中模型 -> 开始
-- =========================================================

-- ---------------------- 工具函数 ----------------------
fn ot_iniFile =
(
	(getDir #temp) + "\\oblique_tex_path.ini"
)

-- 名字归一化：转小写，只保留字母数字（去掉"未命名_"、下划线、中文等）
fn ot_norm s =
(
	local t = toLower (s as string)
	local keep = "abcdefghijklmnopqrstuvwxyz0123456789"
	local o = ""
	for i = 1 to t.count do
	(
		if (findString keep t[i]) != undefined do o += t[i]
	)
	o
)

fn ot_makeDict folder =
(
	local dict = #()
	local dir = dotNetClass "System.IO.Directory"
	local opt = dotNetClass "System.IO.SearchOption"
	local exts = #("*.png", "*.jpg", "*.jpeg", "*.tif", "*.tiff", "*.bmp")
	for e in exts do
	(
		local fs = dir.GetFiles folder e opt.AllDirectories
		for f in fs do
		(
			local k = ot_norm (getFilenameFile f)
			append dict #(k, f)
		)
	)
	dict
)

fn ot_lookup dict nm =
(
	local t = ot_norm nm
	local r = undefined
	local i = 1
	local k = ""

	-- 1) 归一化后完全相等
	while i <= dict.count and r == undefined do
	(
		if dict[i][1] == t do r = dict[i][2]
		i += 1
	)

	-- 2) 材质名以贴图名结尾（未命名_OBL_1389  ->  obl1389）
	i = 1
	while i <= dict.count and r == undefined do
	(
		k = dict[i][1]
		if k.count > 3 and t.count >= k.count do
		(
			if (substring t (t.count - k.count + 1) -1) == k do r = dict[i][2]
		)
		i += 1
	)

	-- 3) 互相包含
	i = 1
	while i <= dict.count and r == undefined do
	(
		k = dict[i][1]
		if k.count > 3 do
		(
			if (findString t k) != undefined do r = dict[i][2]
		)
		i += 1
	)

	r
)

fn ot_applyMap m texFile =
(
	local tex = Bitmaptex filename:texFile
	local ok = false
	try ( m.base_color_map = tex; ok = true ) catch()
	if ok do ( try ( m.base_color_map_on = true ) catch() )
	if not ok do (
		try ( m.diffuseMap = tex; m.diffuseMapOn = true; ok = true ) catch()
	)
	ok
)

fn ot_pickFolder initDir =
(
	local res = undefined
	try
	(
		local dlg = dotNetObject "System.Windows.Forms.FolderBrowserDialog"
		dlg.Description = "请选择倾斜摄影贴图文件夹（.fbm 目录）"
		dlg.ShowNewFolderButton = true
		if initDir != undefined and initDir != "" and ((dotNetClass "System.IO.Directory").Exists initDir) do
		(
			try ( dlg.SelectedPath = initDir ) catch()
		)
		local r = dlg.ShowDialog()
		if (r.ToString() == "OK") do res = dlg.SelectedPath
	)
	catch
	(
		res = getSavePath caption:"请选择倾斜摄影贴图文件夹" initialDir:initDir
	)
	res
)

-- ---------------------- 主流程 ----------------------
fn ot_run folder =
(
	local dict = ot_makeDict folder
	local objs = for o in selection where (o.material != undefined and isKindOf o.material Multimaterial) collect o

	if objs.count == 0 then
	(
		return #("未选中带【多维/子对象】材质的模型", "", "")
	)

	local total = 0
	local hit = 0
	local miss = #()

	for o in objs do
	(
		local mm = o.material
		format "子材质类型：%\n" (classOf mm[1])
		for i = 1 to mm.numsubs do
		(
			local sm = mm[i]
			if sm != undefined do
			(
				total += 1
				local f = ot_lookup dict sm.name
				if f == undefined then
				(
					append miss sm.name
				)
				else
				(
					if (ot_applyMap sm f) do hit += 1
				)
			)
		)
	)

	completeRedraw()
	format "贴图库 % 个文件；对象 %；子材质 %；成功挂图 %；未匹配 %\n" dict.count objs.count total hit miss.count

	local l3 = ""
	if miss.count > 0 do
	(
		l3 = "首个未匹配：" + miss[1]
		format "---- 未匹配材质名（最多显示30个） ----\n"
		local k = 0
		for n in miss while k < 30 do
		(
			format "  %\n" n
			k += 1
		)
	)

	#(
		("对象 " + (objs.count as string) + "  |  子材质 " + (total as string) + "  |  成功挂图 " + (hit as string) + "  |  未匹配 " + (miss.count as string)),
		("贴图库共 " + (dict.count as string) + " 个文件"),
		l3
	)
)

-- ---------------------- 界面 ----------------------
try (destroyDialog rolObliqueTex) catch()

rollout rolObliqueTex "倾斜摄影批量挂图" width:400
(
	label lb1 "贴图根目录（.fbm 文件夹）：" align:#left

	edittext etPath "" text:"" fieldWidth:360 height:20 align:#left

	button btnBrowse "选择文件夹..." width:150 height:26 align:#left

	label lb2 "1) 选中带多维/子对象材质的模型   2) 点下面按钮" align:#left

	button btnRun "开始批量挂图" width:360 height:34 align:#left

	label lbLog "就绪" align:#left width:380
	label lbLog2 "" align:#left width:380
	label lbLog3 "" align:#left width:380

	on rolObliqueTex open do
	(
		local last = getINISetting (ot_iniFile()) "cfg" "texpath"
		if last != undefined and last != "" do etPath.text = last
	)

	on btnBrowse pressed do
	(
		local p = ot_pickFolder etPath.text
		if p != undefined do
		(
			etPath.text = p
			setINISetting (ot_iniFile()) "cfg" "texpath" p
			lbLog.text = "已选择路径，等待执行"
			lbLog2.text = ""
			lbLog3.text = ""
		)
	)

	on btnRun pressed do
	(
		local folder = etPath.text

		if folder == "" then
		(
			messageBox "请先选择贴图文件夹" title:"提示"
		)
		else if not ((dotNetClass "System.IO.Directory").Exists folder) then
		(
			messageBox ("文件夹不存在：\n" + folder) title:"路径错误"
		)
		else
		(
			setINISetting (ot_iniFile()) "cfg" "texpath" folder
			lbLog.text = "处理中..."
			lbLog2.text = ""
			lbLog3.text = ""
			local r = ot_run folder
			lbLog.text = r[1]
			lbLog2.text = r[2]
			lbLog3.text = r[3]
		)
	)
)

createDialog rolObliqueTex style:#(#style_titlebar, #style_sysmenu, #style_toolwindow)
