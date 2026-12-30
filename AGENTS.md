# DBoard 本机构建

- 日常更新使用 `bash Tools/build_app.sh`。标准输出是构建产物的绝对路径，进度输出到标准错误。
- 默认构建保留 Release 的 `-O` 优化，按文件增量编译；缓存固定在 `.build/fast-release-native`，不要在每轮更新中清理缓存或切换参数。
- 需要整模块优化的正式产物时使用 `bash Tools/build_app.sh --full`。该入口采用默认构建器并复用 `.build` 中的正式构建缓存。
- 小改动沿用本轮已经核实的入口，集中修改直接涉及的页面和逻辑。现有共享模型、公共接口或快捷入口只有在当前需求依赖它们时才一起修改。第一份可验证的改动写好后立即编译，再根据结果决定是否扩大检查。
- 日常验证默认不打扰桌面：测试和构建在后台执行，优先使用测试夹具、临时文件、独立剪贴板、屏幕外窗口和发送给测试窗口或控件的事件；视觉验收优先导出测试视图截图。不要激活前台窗口、注入全局键鼠事件或读写系统剪贴板来做日常验证。确实依赖共享桌面的测试先调用 `DesktopTestAccess.requireOptIn()`，直接跳过；只有用户明确同意且桌面空闲时，才为具体用例设置 `DBOARD_ALLOW_DESKTOP_TESTS=1`。安装重启是独立步骤，不用已安装的 D 板跑自动测试。
- 从最窄范围开始：纯文案和低影响布局做局部核对；行为改动优先用 `swift test --filter` 选直接覆盖改动的单个或少数用例。验证通过即停止；仅在用例失败、共享逻辑或数据契约受影响、或存在具体未验证风险时，说明原因再扩大到对应范围，不默认跑完整套件。重跑同一份已构建的代码可加 `--skip-build`，源码或测试有改动时重新编译。
- DBoard 的 Python CLI 定向用例从 `CLITests` 目录运行 `PYTHONDONTWRITEBYTECODE=1 python3 -m unittest -v test_dboard_ai.FeedbackTests.<用例名>`，让 `handoff_fixture` 等同目录夹具正常导入。从仓库根目录跑全量时用 `python3 -m unittest discover -s CLITests -p 'test_dboard_*.py'`，作为后台任务记录日志和退出码。
- 需要本机安装时，在定向测试通过后运行一次 `bash Tools/build_app.sh`。只需局部核对的改动直接走这次 Release 构建。构建期间保持当前应用运行；产物就绪后正常退出，替换可执行文件，运行 `bash Tools/sign_app.sh /Users/zz/Applications/DBoard.app`，立即重启。不要裸调用 codesign，也不要用完整 install.sh 做日常增量安装。
- 更新时只保留正式安装路径这一份可运行的 DBoard.app。需要回滚备份时使用压缩归档，禁止在 Applications 或隐藏临时目录中留下可启动的应用副本。
- 本机增量路径使用当前工具链支持的 native 引擎，该引擎已标记弃用。更新 Swift 工具链后重新验证，必要时先用 --full 构建，不要把失败的增量构建当作成功。

- 用户已授权：D板修复完成且验证通过后，直接同步到本机 `/Users/zz/Applications/DBoard.app` 并正常重启，无需再次询问；仍按上述增量构建、同步配套 CLI／指南与签名规则执行。此授权仅适用于 D板更新，不扩展到其他应用或生产部署。
