-- ============================================================
--  Bore_Dock 插件管理器 —— 独立卸载器
--  · 删除 ProgramData 下的插件包目录
--  · 清理用户配置目录（CHS/ENU）里的旧版平铺残留
--  · 关闭当前会话已打开的面板
--  · 纯 MaxScript，无外联；删除前会弹窗确认
--  用法：把本文件拖进 3ds Max 视口，或在监听器里 fileIn 本文件
-- ============================================================

(
	global BoreDockUninstallDryRun
	if BoreDockUninstallDryRun == undefined do BoreDockUninstallDryRun = false
	global BoreDockUninstallRoot

	fn bdU_Log msg = ( format "[BoreDock-Uninstall] %\n" msg )

	fn bdU_Join arr sep =
	(
		local out = ""
		for i = 1 to arr.count do
		(
			if i > 1 do out += sep
			out += (arr[i] as string)
		)
		out
	)

	-- 1) 关闭当前会话里可能开着的面板
	try( DestroyDialog bore_dock_main )catch()
	try( DestroyDialog bore_dock_Panel )catch()
	try( DestroyDialog bore_dock_Search )catch()
	bore_dock_onoff = false

	-- 2) 定位程序包目录（默认 ProgramData\Autodesk\ApplicationPlugins\Bore_Dock）
	local programData = systemTools.getEnvVariable "ProgramData"
	if programData == undefined or programData.count == 0 do programData = "C:\\ProgramData"
	local bundleRoot = programData + "\\Autodesk\\ApplicationPlugins\\Bore_Dock"
	if BoreDockUninstallRoot != undefined and BoreDockUninstallRoot.count > 0 do bundleRoot = BoreDockUninstallRoot

	-- 3) 收集用户配置目录下的旧版平铺残留（活动配置 + 同级 CHS/ENU）
	local legacyDirs = #()
	local dirKeys = #(#userscripts, #usermacros, #usericons, #userStartupScripts)
	for g in dirKeys do
	(
		local d = getDir g
		if d != undefined and doesDirectoryExist d and findItem legacyDirs d == 0 do append legacyDirs d
	)

	local activeScripts = getDir #userscripts
	if activeScripts != undefined and activeScripts.count > 0 do
	(
		local profileDir = getFilenamePath (substring activeScripts 1 (activeScripts.count - 1))
		local profilesRoot = getFilenamePath (substring profileDir 1 (profileDir.count - 1))
		if doesDirectoryExist profilesRoot do
		(
			for pd in (getDirectories (profilesRoot + "\\*")) do
			(
				for sub in #("scripts", "usermacros", "usericons", "scripts\\startup") do
				(
					local cand = pd + "\\" + sub
					if doesDirectoryExist cand and findItem legacyDirs cand == 0 do append legacyDirs cand
				)
			)
		)
	)

	local legacyFiles = #()
	for d in legacyDirs do
	(
		for pat in #("Bore_Dock.ms", "Bore_Dock.ini", "Bore_Dock.mcr", "Bore_Dock-Bore_Dock.mcr", "Bore_Dock*.mcr", "Bore_Dock*.bmp", "Bore_Dock_Startup.ms", "_Bore*.mcr") do
		(
			for f in (getFiles (d + "\\" + pat)) do
			(
				if findItem legacyFiles f == 0 do append legacyFiles f
			)
		)
	)

	local bundleExists = doesDirectoryExist bundleRoot

	if not bundleExists and legacyFiles.count == 0 then
	(
		if BoreDockUninstallDryRun then bdU_Log "未检测到已安装的插件管理器，无需卸载"
		else messageBox "未检测到已安装的 Bore_Dock 插件管理器。" title:"插件管理器 卸载"
	)
	else
	(
		local go = true
		if not BoreDockUninstallDryRun do
		(
			local msg = "将删除插件管理器程序包：\n" + bundleRoot
			if legacyFiles.count > 0 do msg += "\n并清理用户目录下 " + (legacyFiles.count as string) + " 个旧残留文件。"
			msg += "\n\n此操作不可撤销，继续？"
			go = queryBox msg title:"插件管理器 卸载" beep:false
		)

		if not go then
			bdU_Log "用户取消卸载"
		else
		(
			local removed = #()
			local failed = #()

			-- 4) 递归删除程序包目录：先 MaxScript removeDir，失败再走系统 rmdir
			if bundleExists do
			(
				try( removeDir bundleRoot )catch()
				if doesDirectoryExist bundleRoot do
				(
					try(
						local ec = 0
						hiddendoscommand ("rmdir /s /q \"" + bundleRoot + "\"") startpath:"$max" exitCode:&ec
					)catch()
				)
				if not (doesDirectoryExist bundleRoot) then append removed bundleRoot else append failed bundleRoot
			)

			-- 5) 清理旧残留文件
			for f in legacyFiles do
			(
				try( deleteFile f; append removed (filenameFromPath f) )
				catch( append failed (filenameFromPath f) )
			)

			if BoreDockUninstallDryRun then
			(
				bdU_Log ("removed=" + (bdU_Join removed "、"))
				if failed.count > 0 do bdU_Log ("failed=" + (bdU_Join failed "、"))
			)
			else
			(
				local m = "卸载完成。已移除：\n" + (bdU_Join removed "\n")
				if failed.count > 0 do m += "\n\n以下项目未能删除（可能被占用或权限不足）：\n" + (bdU_Join failed "\n")
				messageBox m title:"插件管理器 卸载"
			)
		)
	)
)
