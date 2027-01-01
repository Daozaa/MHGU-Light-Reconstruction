-- Relink added this Lua function alongside the Vulkan scene filter in PR #106.
if type(rm.reset_settings) ~= 'function' then
    local message = '此 Relink 版本缺少场景滤镜。请更新 Relink 或安装光线重构发布页的宿主升级包。'
    rm.log('warn', message)
    rm.notify('光线重构', message)
    return
end

-- The order in F1 is independent of the parameter slots in scene.half.glsl.
local function slider(slot, label, value, lo, hi, step, help)
    rm.setting_float { id='scene_'..slot, label=label, default=value,
        min=lo, max=hi, step=step, help=help or '' }
end
rm.setting_bool { id='scene_enabled', label='全局光照', default=true,
    help='使用 Vulkan 并关闭 MSAA。此开关控制光照、景深及神经渲染。' }
rm.setting_action { id='restore', label='恢复默认光照', help='仅重置本模组。选保存后下次启动仍生效。',
    fn=function()
        rm.reset_settings()
        rm.notify('光线重构', '已恢复默认光照，保存后下次启动仍生效。')
    end }
rm.setting_choice { id='scene_5', label='采样质量', default='均衡',
    choices={'性能','均衡','精细'} }
rm.setting_choice { id='scene_16', label='光照风格', default='自然',
    choices={'暖阳','晴空','暮色','自然'}, help='自然保留游戏本色，暖阳增加冷暖变化，晴空提高主光，暮色使用低角度橙色主光。' }
slider(21,'主光旋转角度',150,-180,180,5,'改变主光与阴影的方向，单位为度。游戏原有的烘焙光照仍会保留。')
slider(17,'主光强度',1.05,0,1.5,0.05,'按表面朝向改变光照。光源固定在世界空间，转动镜头时保持方向。')
slider(24,'明暗对比',1.0,0,2,0.05,'调节同一物件上亮面与暗面的层次。保留原有光照和颜色。')
slider(23,'法线平滑',1.20,0,2,0.05,'增大曲面拟合范围，缓和低多边形的棱角。只影响光照，保留原贴图。')
slider(19,'材质细节',0.45,0,1.5,0.05,'调节表面纹理的局部明暗细节。')
slider(0,'间接光强度',1.85,0,4,0.05,'增强附近受光表面照向背光面的漫反射。设为 0 关闭间接光。')
slider(1,'间接光半径',480,30,800,10,'扩大可参与反弹的表面范围，包含地面和远处的墙面。')
slider(2,'颜色反弹',1.10,0,2,0.05)
rm.setting_bool { id='scene_14', label='AO 环境光遮蔽', default=true }
slider(3,'AO 遮蔽强度',0.95,0,1.5,0.05)
slider(8,'AO 遮蔽半径',150,20,360,10,'小半径强调脚底和物体缝隙，大半径扩大阴影范围。')
rm.setting_bool { id='scene_15', label='SSR 屏幕空间反射', default=true }
slider(6,'SSR 反射强度',0.90,0,2,0.05)
slider(9,'SSR 表面粗糙度',0.40,0,1,0.05,'提高粗糙度可以弱化倒影、扩大模糊范围。')
slider(11,'定向接触阴影',0.35,0,0.7,0.025,'屏幕空间近距离阴影，与主光方向一致。')
slider(10,'高光柔晕',0.05,0,0.6,0.025,'在明亮区域周围加入柔和的光晕。')
slider(12,'远景空气透视',0.10,0,0.35,0.025,'随距离逐渐增强，覆盖中景、远山和天际。设为 0 关闭。')
rm.setting_bool { id='scene_7', label='RTX 硬件光追（实验）', default=false,
    help='增加硬件光追软阴影和远距离遮蔽，增强间接光。使用当前可见几何，不支持时自动回退。' }
slider(20,'RTX 体积光',0.10,0,1.5,0.05,'采样相机到表面之间的阳光可见性，产生体积光和阴影。设为 0 可降低光追耗时。')
slider(18,'RTX 软阴影',0.80,0,1,0.05,'开启硬件光追后生效。用阴影分布视图可观察遮挡区域。')
slider(13,'光追混合比例',0.70,0,1,0.05,'只在硬件光追开启时生效。')
rm.setting_choice { id='scene_26', label='景深模式', default='关闭',
    choices={'关闭','自动','手动'}, help='需要支持场景后处理的 Relink。自动跟随镜头目标距离，手动锁定焦点。HUD 保持清晰。' }
slider(27,'手动对焦距离',600,50,10000,10,'仅在手动模式生效。单位为游戏世界距离，调小对焦近处，调大对焦远处。')
slider(28,'景深虚化强度',0.90,0,2,0.05,'调节焦外模糊程度。设为 0 跳过景深，保留光照效果。')
slider(29,'景深清晰范围',0.30,0.05,0.80,0.025,'增大可让前后更多物体保持清晰。战斗时可适当调高，拍照时可调低。')
if type(rm.scene_nr_status) == 'function' then
    rm.setting_choice { id='scene_30', label='DLSS 5 神经渲染', default='关闭',
        choices={'关闭','开启','左原图 · 右增强'},
        help='实验功能。需要 Scene FX 8、匹配的 033 Vulkan 组件与 RTX 50。只在合成模式生效，请先关闭 GI 和 RTX 对比。' }
    slider(31,'神经渲染强度',0.75,0,1,0.05,'调节神经渲染强度，设为 0 可跳过推理。与 RTX 光追开关独立。')
    slider(32,'结构细节',1.0,0,1.5,0.05,'调整模型对纹理、褶皱与物体接触面的增强幅度。')
    slider(33,'局部明暗',0.40,0,1,0.05,'调节局部光影变化。较低时更接近游戏原色。')
    slider(34,'皮肤细节',0.50,0,1,0.05,'控制人物皮肤的细节增强。')
end
rm.setting_action { id='nr_status', label='检查神经渲染状态', help='查看最近一帧的模型状态和未启用原因。',
    fn=function()
        local message
        if type(rm.scene_nr_status) ~= 'function' then
            message = '当前宿主没有 DLSS 5 接口，请使用 Scene FX 8 升级包。'
        elseif not rm.config_get_bool('scene_enabled') or rm.config_get_choice('scene_30') == '关闭'
            or rm.config_get_float('scene_31') <= 0 then
            message = '未开启。请开启全局光照和神经渲染，并将强度设为正数。'
        elseif rm.config_get_choice('scene_4') ~= '合成' or rm.config_get_bool('scene_22') or rm.config_get_bool('scene_25') then
            message = '已暂停。请选择合成并关闭 GI 与 RTX 对比。'
        else
            local status = rm.scene_nr_status()
            message = ({[1]='已完成 DLSS 5 推理，使用原生分辨率。',
                [-1]='缺少匹配的 033 组件，请检查 LightReconstruction/NR 并重启。',
                [-2]='需要 RTX 50 系列和兼容 Vulkan 驱动，请关闭兼容模式。',
                [-4]='请关闭 HDR 和平滑渐变，使用 SDR 8 位场景颜色。',
                [-3]='模型初始化或推理失败，已保留普通光照。详情见 log.txt。'})[status]
                or '等待有效场景。请使用 Vulkan 并关闭 MSAA。'
        end
        rm.notify('光线重构', message)
    end }
rm.setting_choice { id='scene_4', label='光照显示', default='合成',
    choices={'合成','仅间接光','仅遮蔽','左原图 · 右合成','表面法线','仅反射','光追命中','阴影分布'},
    help='遮蔽和阴影越亮表示越强。间接光和反射已放大。光追命中只显示硬件射线读到的颜色。' }
rm.setting_bool { id='scene_25', label='GI 左右对比', default=false,
    help='合成模式下左侧关 GI，右侧开 GI。两侧使用相同的主光、AO、反射与雾效。优先于 RTX 左右对比。' }
rm.setting_bool { id='scene_22', label='RTX 左右对比', default=false,
    help='请先开启 RTX 并选择合成。左侧为常规光照，右侧为 RTX，同帧对比。' }
rm.log('info', 'Light Reconstruction 0.7.0 controls ready. Vulkan / MSAA off.')
