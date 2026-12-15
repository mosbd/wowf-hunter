local _, ns = ...

-- 《魔兽世界：无限》(1.60 / Interface 16001) 18大猎人宠物家族专属技能与食谱
ns.PET_FAMILIES_BY_ID = {
    [1]  = { name = "狼",     skill = "狂怒之嚎 (全队近战攻强+1分钟)", diet = "肉" },
    [2]  = { name = "猫科",   skill = "潜行 (破隐首击+50%伤害)",       diet = "肉、鱼" },
    [3]  = { name = "蜘蛛",   skill = "蛛网 (12级·20码定身4秒+腐蚀)",  diet = "纯肉" },
    [4]  = { name = "熊",     skill = "横扫 (12级·5秒CD顺劈3目标)",    diet = "杂食(鱼/肉/面包/果/菇/奶酪)" },
    [5]  = { name = "野猪",   skill = "冲锋 (定身1秒+下次高攻强)",     diet = "杂食(鱼/肉/面包/果/菇/奶酪)" },
    [6]  = { name = "鳄鱼",   skill = "肢解 (致伤减疗25%)",            diet = "肉、鱼" },
    [7]  = { name = "食腐鸟", skill = "挫志尖啸 (群伤+降近战攻强)",    diet = "肉、鱼" },
    [8]  = { name = "螃蟹",   skill = "钳夹 (减速50%持续9秒)",         diet = "鱼、面包、蘑菇、水果" },
    [9]  = { name = "猩猩",   skill = "雷霆践踏 (范围群伤拉怪)",       diet = "蘑菇、水果" },
    [11] = { name = "迅猛龙", skill = "野蛮撕裂 (持续流血DOT)",        diet = "肉" },
    [12] = { name = "陆行鸟", skill = "尘雾 (降低目标护甲30秒)",       diet = "奶酪、蘑菇、水果" },
    [20] = { name = "蝎子",   skill = "蝎毒 (叠层自然毒伤)",           diet = "肉" },
    [21] = { name = "海龟",   skill = "甲壳护盾 (减伤50%持续12秒)",    diet = "鱼、蘑菇、水果" },
    [24] = { name = "蝙蝠",   skill = "音爆 (伤害+降低施法速度30%)",   diet = "蘑菇、水果" },
    [25] = { name = "土狼",   skill = "撕裂筋腱 (减速50%+流血)",       diet = "肉、水果" },
    [26] = { name = "猛禽",   skill = "归我了！(伤害+缴械3秒)",        diet = "肉" },
    [27] = { name = "风蛇",   skill = "闪电吐息 (20码远程自然伤害)",   diet = "鱼、奶酪、面包" },
    [28] = { name = "狐狸",   skill = "诡术之舞 (+50%闪避与攻速12秒)", diet = "肉" },
}

ns.PET_FAMILIES_BY_NAME = {}
for _, f in pairs(ns.PET_FAMILIES_BY_ID) do
    ns.PET_FAMILIES_BY_NAME[f.name] = f
end
ns.PET_FAMILIES_BY_NAME["豹"] = ns.PET_FAMILIES_BY_ID[2]
ns.PET_FAMILIES_BY_NAME["龟"] = ns.PET_FAMILIES_BY_ID[21]
ns.PET_FAMILIES_BY_NAME["猫头鹰"] = ns.PET_FAMILIES_BY_ID[26]
ns.PET_FAMILIES_BY_NAME["掠食鸟"] = ns.PET_FAMILIES_BY_ID[26]

-- 全43张《无限》地图稀有精英、猎人特殊名宠与高危巡逻精英 (含精确坐标与等级，共 457 条)
ns.MOB_DB = {
    [61] = { name="索罗斯·莱特芬格", kind="rare", lvl=11, fam=0, zones={[1429]={{52.6,59.2}}} },
    [79] = { name="监工纳尔格", kind="rare", lvl=10, fam=0, zones={[1429]={{39.8,79.6}}} },
    [99] = { name="狡猾的莫加尼", kind="rare", lvl=10, fam=0, zones={[1429]={{31.6,64.8}}} },
    [100] = { name="格拉夫·疾齿", kind="rare", lvl=12, fam=0, zones={[1429]={{27.2,89.5}}} },
    [412] = { name="缝合怪", kind="danger", lvl=35, fam=0, zones={[1431]={{52.0,48.0},{73.0,46.0}}}, note="暮色森林大路巡逻憎恶！" },
    [462] = { name="乌尔图斯", kind="rare", lvl=26, fam=7, zones={[1436]={{52.4,25.0}}} },
    [471] = { name="母蜘蛛", kind="tame", lvl=10, fam=3, zones={[1429]={{61.6,48.0}}}, note="艾尔文矿洞精英蜘蛛" },
    [472] = { name="费德菲尼尔", kind="rare", lvl=12, fam=0, zones={[1429]={{66.6,40.9}}} },
    [503] = { name="玛拉索姆公爵", kind="rare", lvl=31, fam=0, zones={[1431]={{25.3,28.7}}} },
    [506] = { name="利爪队长", kind="rare", lvl=18, fam=0, zones={[1436]={{37.0,31.8}}} },
    [507] = { name="芬罗斯", kind="rare", lvl=32, fam=0, zones={[1431]={{62.6,41.8}}} },
    [519] = { name="斯拉克", kind="rare", lvl=15, fam=0, zones={[1436]={{31.2,36.2}}} },
    [520] = { name="布拉克", kind="rare", lvl=19, fam=0, zones={[1436]={{33.2,38.4}}} },
    [521] = { name="鲁伯斯", kind="rare", lvl=23, fam=1, zones={[1431]={{34.6,28.0}}}, note="暮色森林23级稀有暗影狼" },
    [522] = { name="摩拉迪姆", kind="danger", lvl=35, fam=0, zones={[1431]={{18.5,34.0}}}, note="乌鸦岭墓地游荡骷髅杀手！" },
    [534] = { name="奈法鲁", kind="rare", lvl=34, fam=0, zones={[1431]={{62.6,82.4}}} },
    [572] = { name="莱布里萨斯", kind="rare", lvl=19, fam=0, zones={[1436]={{63.0,65.0}}} },
    [573] = { name="死神4000型", kind="rare", lvl=20, fam=0, zones={[1436]={{44.8,36.6}}} },
    [574] = { name="纳拉克西斯", kind="rare", lvl=27, fam=3, zones={[1431]={{86.4,48.8}}} },
    [584] = { name="卡松", kind="rare", lvl=27, fam=0, zones={[1433]={{35.0,9.6}}} },
    [596] = { name="被洗脑的贵族", kind="rare", lvl=18, fam=0, zones={[1436]={{41.3,75.6}}} },
    [599] = { name="玛里莎·杜派格", kind="rare", lvl=18, fam=0, zones={[1436]={{43.8,79.0}}} },
    [616] = { name="查特", kind="rare", lvl=23, fam=3, zones={[1433]={{51.3,41.6}}} },
    [723] = { name="莫什奥格屠夫", kind="rare", lvl=44, fam=0, zones={[1434]={{49.6,31.6}}} },
    [731] = { name="虎王邦加拉什", kind="tame", lvl=43, fam=2, zones={[1434]={{38.2,35.6}}}, note="荆棘谷精英白虎王" },
    [763] = { name="失落者酋长", kind="rare", lvl=39, fam=0, zones={[1435]={{61.8,21.2}}} },
    [771] = { name="指挥官菲斯托姆", kind="rare", lvl=32, fam=0, zones={[1431]={{17.4,35.4}}} },
    [947] = { name="沉默的罗恩", kind="rare", lvl=26, fam=0, zones={[1433]={{76.2,40.6}}} },
    [1037] = { name="龙喉军官", kind="rare", lvl=30, fam=0, zones={[1437]={{48.4,47.4}}} },
    [1063] = { name="玉龙", kind="rare", lvl=47, fam=0, zones={[1435]={{69.6,55.6}}} },
    [1106] = { name="失落者厨师", kind="rare", lvl=37, fam=0, zones={[1435]={{64.4,22.8}}} },
    [1112] = { name="吸血寡妇", kind="rare", lvl=24, fam=3, zones={[1437]={{46.4,64.3}}} },
    [1119] = { name="雪盲石腭怪", kind="rare", lvl=12, fam=0, zones={[1426]={{72.2,52.2}}} },
    [1130] = { name="游荡的冰爪熊", kind="rare", lvl=12, fam=4, zones={[1426]={{56.8,56.8}}} },
    [1137] = { name="饥饿的雪怪", kind="rare", lvl=9, fam=0, zones={[1426]={{43.5,48.8}}} },
    [1140] = { name="刺喉雌龙", kind="rare", lvl=31, fam=11, zones={[1437]={{68.0,30.0}}} },
    [1225] = { name="奥尔苏迪", kind="tame", lvl=20, fam=4, zones={[1432]={{39.6,66.8}}}, note="洛克莫丹20级精英大黑熊" },
    [1260] = { name="霜鬃长老", kind="rare", lvl=11, fam=0, zones={[1426]={{21.3,52.7}}} },
    [1398] = { name="大头目加尔高什", kind="rare", lvl=22, fam=0, zones={[1432]={{69.2,66.6}}} },
    [1399] = { name="玛高什", kind="rare", lvl=21, fam=0, zones={[1432]={{70.0,65.4}}} },
    [1424] = { name="掘地工头目", kind="rare", lvl=15, fam=0, zones={[1436]={{46.2,18.8}}} },
    [1425] = { name="格瑞兹拉克", kind="rare", lvl=15, fam=0, zones={[1432]={{35.4,27.8}}} },
    [1531] = { name="失落的灵魂", kind="rare", lvl=6, maxLvl=7, fam=0, zones={[1420]={{53.2,46.6}}} },
    [1533] = { name="痛苦的灵魂", kind="rare", lvl=8, maxLvl=9, fam=0, zones={[1420]={{44.8,31.7}}} },
    [1552] = { name="金鳞蜥蜴", kind="rare", lvl=45, fam=0, zones={[1434]={{43.6,47.2}}} },
    [1720] = { name="布鲁高·铁拳", kind="rare", lvl=26, fam=0, zones=nil },
    [1837] = { name="血色法官", kind="rare", lvl=60, fam=0, zones={[1422]={{42.6,18.4}}} },
    [1838] = { name="血色质问者", kind="rare", lvl=61, fam=0, zones={[1422]={{46.2,14.6}}} },
    [1839] = { name="血色高阶牧师", kind="rare", lvl=63, fam=0, zones={[1422]={{54.4,23.8}}} },
    [1841] = { name="血色刽子手", kind="rare", lvl=60, fam=0, zones={[1422]={{45.6,18.4}}} },
    [1843] = { name="工头杰瑞斯", kind="rare", lvl=62, fam=0, zones={[1422]={{46.2,15.4}}} },
    [1844] = { name="工头玛希瑞德", kind="rare", lvl=58, fam=0, zones={[1422]={{47.0,34.2}}} },
    [1847] = { name="弗曼恩", kind="rare", lvl=52, fam=0, zones={[1422]={{45.8,52.4}}} },
    [1848] = { name="玛达萨尔", kind="rare", lvl=56, fam=0, zones={[1422]={{51.4,79.4}}} },
    [1849] = { name="恐怖耳语者", kind="rare", lvl=58, fam=0, zones={[1422]={{60.8,59.9}}} },
    [1850] = { name="普特迪乌斯", kind="rare", lvl=58, fam=0, zones={[1422]={{43.4,67.8}}} },
    [1851] = { name="哈斯克", kind="rare", lvl=62, fam=0, zones={[1422]={{64.0,37.2}}} },

    [1885] = { name="血色铁匠", kind="rare", lvl=59, fam=0, zones={[1422]={{45.2,13.6}}} },
    [1910] = { name="穆亚德", kind="rare", lvl=10, fam=0, zones={[1420]={{36.2,42.6}}} },
    [1911] = { name="迪布", kind="rare", lvl=12, fam=0, zones={[1420]={{58.8,27.2}}} },
    [1920] = { name="达拉然书记员", kind="rare", lvl=21, fam=0, zones={[1421]={{63.0,63.6}}} },
    [1936] = { name="农夫索利丹", kind="rare", lvl=8, fam=0, zones={[1420]={{36.8,49.6}}} },
    [1944] = { name="腐皮惩戒者", kind="rare", lvl=22, fam=0, zones={[1421]={{66.9,24.6}}} },
    [1948] = { name="斯纳麦恩", kind="rare", lvl=23, fam=0, zones={[1421]={{65.6,23.7}}} },
    [2090] = { name="马鲁克·龙鳞", kind="rare", lvl=23, fam=0, zones={[1437]={{48.0,74.6}}} },
    [2108] = { name="加内格·焦颅", kind="rare", lvl=29, fam=0, zones={[1437]={{39.2,46.6}}} },
    [2172] = { name="雌性森林陆行鸟", kind="rare", lvl=20, fam=12, zones={[1439]={{37.6,92.0}}} },
    [2175] = { name="影爪", kind="rare", lvl=13, fam=2, zones={[1439]={{39.6,38.2}}} },
    [2184] = { name="莫嘉泽尔", kind="rare", lvl=17, fam=0, zones={[1439]={{42.8,61.0}}} },
    [2186] = { name="卡尼沃斯", kind="rare", lvl=16, fam=0, zones={[1439]={{40.2,77.4}}} },
    [2191] = { name="利斯林", kind="rare", lvl=14, fam=0, zones={[1439]={{46.8,36.6}}} },
    [2192] = { name="召火者拉迪森", kind="rare", lvl=19, fam=0, zones={[1439]={{39.0,86.6}}} },
    [2258] = { name="狂怒的石元素", kind="rare", lvl=37, fam=0, zones={[1416]={{73.0,46.2}}} },
    [2283] = { name="鸦爪摄政者", kind="rare", lvl=22, fam=0, zones={[1421]={{57.4,70.8}}} },
    [2447] = { name="纳瑞尔拉萨斯", kind="rare", lvl=44, fam=0, zones={[1416]={{74.4,53.4}},[1424]={{65.4,19.2}}} },
    [2452] = { name="斯格霍尔", kind="rare", lvl=36, fam=0, zones={[1416]={{31.8,54.6}}} },
    [2453] = { name="洛格罗什", kind="rare", lvl=39, fam=0, zones={[1416]={{52.4,45.8}}} },
    [2476] = { name="大型洛克鳄", kind="rare", lvl=22, fam=6, zones={[1432]={{57.9,30.3}}} },
    [2529] = { name="阿鲁高之子", kind="danger", lvl=25, fam=0, zones={[1421]={{46.5,42.0},{52.0,28.0},{43.0,62.0}}}, note="25级骷髅巡逻狼人，注意绕行！" },
    [2541] = { name="萨克拉希斯", kind="rare", lvl=45, fam=0, zones={[1434]={{28.4,62.4}}} },
    [2598] = { name="达贝尔·蒙特罗斯", kind="rare", lvl=39, fam=0, zones={[1417]={{28.0,62.8}}} },
    [2600] = { name="歌唱者", kind="rare", lvl=34, fam=0, zones={[1417]={{33.3,27.6}}} },
    [2601] = { name="弗尔伯利", kind="rare", lvl=42, fam=0, zones={[1417]={{20.0,65.6}}} },
    [2602] = { name="鲁尔·巨石", kind="rare", lvl=39, fam=0, zones={[1417]={{18.2,68.4}}} },
    [2603] = { name="考沃克", kind="rare", lvl=36, fam=0, zones={[1417]={{31.6,45.8}}} },
    [2604] = { name="碎骨者穆罗克", kind="rare", lvl=39, fam=0, zones={[1417]={{53.8,79.4}}} },
    [2605] = { name="扎拉斯·枯木", kind="rare", lvl=40, fam=0, zones={[1417]={{68.6,80.8}}} },
    [2606] = { name="屠戮者尼玛尔", kind="rare", lvl=37, fam=0, zones={[1417]={{64.0,67.4}}} },
    [2609] = { name="地占师弗林塔格", kind="rare", lvl=40, fam=0, zones={[1417]={{82.8,32.2}}} },
    [2744] = { name="暗炉指挥官", kind="rare", lvl=40, fam=0, zones={[1418]={{41.4,26.6}}} },
    [2749] = { name="攻城傀儡", kind="rare", lvl=40, fam=0, zones={[1418]={{35.6,42.9}}} },
    [2751] = { name="作战傀儡", kind="rare", lvl=36, fam=0, zones={[1418]={{50.4,27.2}}} },
    [2752] = { name="拉姆布勒", kind="rare", lvl=45, fam=0, zones={[1418]={{13.2,85.0}}} },
    [2753] = { name="巴纳布斯", kind="rare", lvl=38, fam=0, zones={[1418]={{47.4,71.4}}} },
    [2754] = { name="安纳塞姆斯", kind="rare", lvl=45, fam=0, zones={[1418]={{33.0,64.2}}} },
    [2779] = { name="纳兹加克王子", kind="rare", lvl=41, fam=0, zones={[1417]={{22.5,86.8}}} },
    [2850] = { name="断牙", kind="rare", lvl=37, fam=0, zones={[1418]={{52.8,28.4}}}, note="荒芜之地37级1.0极速攻速神宠之王！" },
    [2931] = { name="扎里科特", kind="danger", lvl=55, fam=7, zones={[1418]={{42.0,58.0}}}, note="荒芜之地55级骷髅巡逻秃鹫！" },
    [3056] = { name="鬼嚎", kind="rare", lvl=12, fam=0, zones={[1412]={{39.5,23.9}}} },
    [3068] = { name="马兹拉纳其", kind="rare", lvl=9, fam=12, zones={[1412]={{39.4,44.2}}}, note="莫高雷9级粉红稀有陆行鸟" },
    [3253] = { name="异种收割者", kind="rare", lvl=24, fam=0, zones={[1413]={{44.6,69.8}}} },
    [3270] = { name="秘法师拉佐斯诺特", kind="rare", lvl=15, fam=0, zones={[1413]={{58.2,26.4}}} },
    [3281] = { name="萨科斯", kind="tame", lvl=4, fam=20, zones={[1411]={{40.6,67.2}}}, note="杜隆塔尔新手谷名蝎" },
    [3295] = { name="淤泥兽", kind="rare", lvl=19, fam=0, zones={[1413]={{56.4,8.4}}} },
    [3398] = { name="格沙拉罕", kind="rare", lvl=20, fam=0, zones={[1413]={{46.5,39.3}}} },
    [3470] = { name="拉索利安", kind="rare", lvl=15, fam=0, zones={[1413]={{47.4,19.0}}} },
    [3475] = { name="埃其亚基", kind="tame", lvl=16, fam=2, zones={[1413]={{55.8,17.2}}}, note="任务号角召唤纯白狮，颜值神宠" },
    [3535] = { name="恶臭的黑苔兽", kind="rare", lvl=13, fam=0, zones={[1438]={{42.8,28.6}}} },
    [3581] = { name="下水道鳄鱼", kind="rare", lvl=50, fam=6, zones={[1453]={{70.1,65.4}}} },
    [3586] = { name="矿工约翰森", kind="rare", lvl=19, fam=0, zones=nil },
    [3652] = { name="鞭笞者特里高雷", kind="rare", lvl=19, fam=0, zones={[1413]={{48.3,33.1}}} },
    [3672] = { name="博艾恩", kind="rare", lvl=20, fam=0, zones={[1413]={{49.1,33.9}}} },
    [3735] = { name="药剂师法尔瑟斯", kind="rare", lvl=22, fam=0, zones={[1440]={{33.2,21.0}}} },
    [3736] = { name="屠杀者摩迪沙尔", kind="rare", lvl=23, fam=0, zones={[1440]={{75.2,72.4}}} },
    [3773] = { name="阿克瑞鲁斯", kind="rare", lvl=26, fam=0, zones={[1440]={{27.6,63.0}}} },
    [3792] = { name="恐狼族长", kind="rare", lvl=32, fam=0, zones={[1440]={{50.6,39.0}}} },
    [3872] = { name="死亡之誓", kind="rare", lvl=25, fam=0, zones=nil },
    [4015] = { name="巨翼雄兽", kind="rare", lvl=25, fam=0, zones={[1442]={{47.2,43.4}}} },
    [4030] = { name="狂怒的树人", kind="rare", lvl=30, fam=0, zones={[1442]={{32.0,70.2}}} },
    [4066] = { name="纳尔塔萨", kind="rare", lvl=30, fam=0, zones={[1442]={{25.5,11.6}}} },
    [4132] = { name="异种破坏者", kind="rare", lvl=37, fam=0, zones={[1441]={{69.4,85.4}}} },
    [4339] = { name="布雷姆戈", kind="rare", lvl=45, fam=0, zones={[1445]={{43.0,77.8}}} },
    [4380] = { name="暗雾寡妇蛛", kind="rare", lvl=40, fam=3, zones={[1445]={{31.0,20.6}}} },
    [4425] = { name="盲眼猎手", kind="rare", lvl=32, fam=24, zones=nil },
    [4842] = { name="唤地者哈穆加", kind="rare", lvl=32, fam=0, zones=nil },
    [5343] = { name="莎尔莱", kind="rare", lvl=46, fam=0, zones={[1444]={{27.2,68.8}}} },
    [5345] = { name="钻石头", kind="rare", lvl=45, fam=0, zones={[1444]={{22.6,58.0}}} },
    [5346] = { name="潜行者布拉多尔", kind="rare", lvl=48, fam=0, zones={[1444]={{52.6,59.6}}} },
    [5347] = { name="滑翔者安蒂鲁斯", kind="rare", lvl=48, fam=0, zones={[1444]={{54.6,72.6}}} },
    [5348] = { name="睡梦守卫弗克托", kind="rare", lvl=62, fam=0, zones=nil },
    [5349] = { name="阿拉瑟希斯", kind="rare", lvl=49, fam=27, zones={[1444]={{46.0,23.8}}} },
    [5350] = { name="基洛特", kind="rare", lvl=47, fam=0, zones={[1444]={{76.8,65.4}}} },
    [5352] = { name="灰腹老熊", kind="rare", lvl=43, fam=4, zones={[1444]={{68.0,48.0}}} },
    [5354] = { name="纳尔利夫", kind="rare", lvl=44, fam=0, zones={[1444]={{71.4,58.0}}} },
    [5356] = { name="咆哮者", kind="rare", lvl=42, fam=1, zones={[1444]={{79.0,38.6}}} },
    [5399] = { name="食尸者维萨克", kind="rare", lvl=48, fam=0, zones=nil },
    [5400] = { name="泽基斯", kind="rare", lvl=49, fam=0, zones=nil },
    [5785] = { name="海特拉什", kind="rare", lvl=11, fam=0, zones={[1412]={{37.6,20.6}}} },
    [5786] = { name="断矛", kind="rare", lvl=9, fam=0, zones={[1412]={{48.5,72.0}}} },
    [5787] = { name="执行者埃米尔冈德", kind="rare", lvl=11, fam=0, zones={[1412]={{40.4,17.0}}} },
    [5797] = { name="艾恩·流水", kind="danger", isRare=true, lvl=26, fam=0, zones={[1413]={{46.0,69.8}}}, note="南贫瘠大路4人联盟骑兵巡逻队！" },
    [5798] = { name="索拉·羽月", kind="danger", isRare=true, lvl=25, fam=0, zones={[1413]={{46.2,67.2}}}, note="南贫瘠大路4人联盟骑兵巡逻队！" },
    [5799] = { name="汉娜·刃叶", kind="danger", isRare=true, lvl=24, fam=0, zones={[1413]={{46.1,68.2}}}, note="南贫瘠大路4人联盟骑兵巡逻队！" },
    [5800] = { name="马库斯·拜尔", kind="danger", isRare=true, lvl=24, fam=0, zones={[1413]={{46.1,68.9}}}, note="南贫瘠大路4人联盟骑兵巡逻队！" },
    [5807] = { name="扫荡者", kind="rare", lvl=10, fam=2, zones={[1412]={{49.9,26.3}}}, note="莫高雷10级1.2快攻速稀有狮" },
    [5808] = { name="科卡尼斯", kind="rare", lvl=9, fam=0, zones={[1411]={{46.6,79.2}}} },
    [5809] = { name="指挥官萨拉菲尔", kind="rare", lvl=9, fam=0, zones={[1411]={{59.4,58.8}}} },
    [5822] = { name="斯考恩", kind="rare", lvl=11, fam=0, zones={[1411]={{52.6,8.8}}} },
    [5823] = { name="死亡毒蝎", kind="rare", lvl=11, fam=20, zones={[1411]={{37.0,50.4}}} },
    [5824] = { name="獠牙队长", kind="rare", lvl=11, fam=0, zones={[1411]={{44.4,49.4}}} },
    [5826] = { name="吉欧洛德·杂斑", kind="rare", lvl=9, fam=0, zones={[1411]={{43.8,49.4}}} },
    [5827] = { name="布隆塔斯", kind="rare", lvl=27, fam=0, zones={[1413]={{47.5,61.9}}} },
    [5828] = { name="狮王休玛", kind="rare", lvl=23, fam=2, zones={[1413]={{62.0,33.6}}}, note="棘齿城北歪脖子树下唯一黑狮，信仰神宠！" },
    [5829] = { name="土狼斯诺特", kind="rare", lvl=17, fam=25, zones={[1413]={{40.6,23.6}}} },
    [5830] = { name="莱丝塔伦", kind="rare", lvl=19, fam=0, zones={[1413]={{40.1,15.0}}} },
    [5831] = { name="迅鬃斑马", kind="rare", lvl=21, fam=0, zones={[1413]={{60.4,33.0}}} },
    [5832] = { name="雷蹄蜥蜴", kind="rare", lvl=24, fam=0, zones={[1413]={{46.9,78.9}}} },
    [5834] = { name="天空之刃艾泽里", kind="rare", lvl=25, fam=27, zones={[1413]={{45.0,62.6}}}, note="南贫瘠25级鲜红稀有风蛇，高颜值！" },
    [5835] = { name="工头葛瑞尔斯", kind="rare", lvl=19, fam=0, zones={[1413]={{56.2,8.6}}} },
    [5836] = { name="技师维尔雷格", kind="rare", lvl=19, fam=0, zones={[1413]={{56.2,8.7}}} },
    [5837] = { name="石臂", kind="rare", lvl=15, fam=0, zones={[1413]={{42.2,24.4}}} },
    [5838] = { name="断矛", kind="rare", lvl=17, fam=0, zones={[1413]={{56.6,43.4}}} },
    [5841] = { name="石枪", kind="rare", lvl=17, fam=0, zones={[1413]={{54.9,43.7}}} },
    [5842] = { name="“跳跃者”塔克", kind="rare", lvl=19, fam=11, zones={[1413]={{60.4,9.4}}}, note="极速奔跑黑色迅猛龙，掉任务触发蛋" },
    [5847] = { name="赫金·石须", kind="rare", lvl=24, fam=0, zones={[1413]={{47.0,83.8}}} },
    [5848] = { name="玛尔金·麦酒", kind="rare", lvl=25, fam=0, zones={[1413]={{49.4,84.4}}} },
    [5849] = { name="矿工弗雷姆", kind="rare", lvl=24, fam=0, zones={[1413]={{47.5,85.4}}} },
    [5851] = { name="基洛戈·锤趾队长", kind="rare", lvl=27, fam=0, zones={[1413]={{49.4,83.6}}} },
    [5859] = { name="哈格", kind="rare", lvl=26, fam=0, zones={[1413]={{42.6,79.0}}} },
    [5863] = { name="土地祭司古科罗克", kind="rare", lvl=19, fam=0, zones={[1413]={{43.2,48.6}}} },
    [5864] = { name="斯文格加特·矛鬃", kind="rare", lvl=22, fam=0, zones={[1413]={{43.4,48.0}}} },
    [5865] = { name="迪舒", kind="rare", lvl=13, fam=2, zones={[1413]={{51.0,20.6}}} },
    [5912] = { name="变异精灵龙", kind="rare", lvl=20, fam=0, zones=nil },
    [5915] = { name="拉文诺克修士", kind="rare", lvl=29, fam=0, zones={[1442]={{28.2,12.8}}} },
    [5916] = { name="哨兵阿玛拉珊", kind="rare", lvl=27, fam=0, zones={[1442]={{35.0,16.0}}} },
    [5928] = { name="悲哀之翼", kind="rare", lvl=27, fam=0, zones={[1442]={{49.8,37.2}}} },
    [5930] = { name="瑞雯", kind="rare", lvl=28, fam=0, zones={[1442]={{29.4,69.5}}} },
    [5931] = { name="工头里格尔", kind="rare", lvl=24, fam=0, zones={[1442]={{65.6,51.4}}} },
    [5932] = { name="工头维普弗恩", kind="rare", lvl=22, fam=0, zones={[1442]={{64.4,54.4}}} },
    [5933] = { name="被流放的阿切鲁斯", kind="rare", lvl=31, fam=0, zones={[1441]={{20.8,32.0}}} },
    [5934] = { name="哈特拉斯", kind="rare", lvl=32, fam=0, zones={[1441]={{16.6,41.4}}} },
    [5935] = { name="不可战胜的的铁眼", kind="rare", lvl=37, fam=0, zones={[1441]={{85.6,74.4}}} },
    [5937] = { name="邪刺恐蝎", kind="rare", lvl=35, fam=20, zones={[1441]={{71.8,69.4}}} },
    [6118] = { name="瓦罗森的幽灵", kind="rare", lvl=48, fam=0, zones={[1447]={{16.4,70.4}}} },
    [6228] = { name="黑铁大师", kind="rare", lvl=33, fam=0, zones=nil },
    [6488] = { name="死灵勇士", kind="rare", lvl=33, fam=0, zones=nil },
    [6489] = { name="铁脊死灵", kind="rare", lvl=33, fam=0, zones=nil },
    [6490] = { name="永醒的艾希尔", kind="rare", lvl=33, fam=0, zones=nil },
    [6498] = { name="魔暴龙", kind="danger", lvl=54, maxLvl=55, fam=0, zones={[1449]={{46.0,56.0}}}, note="环形山巡逻巨兽，小心背后！" },
    [6499] = { name="铁皮魔暴龙", kind="danger", lvl=55, fam=0, zones={[1449]={{58.0,72.0}}}, note="环形山巡逻巨兽，小心背后！" },
    [6500] = { name="霸王魔暴龙", kind="danger", lvl=55, fam=0, zones={[1449]={{33.0,45.0}}}, note="环形山巡逻霸主，小心背后！" },
    [6581] = { name="暴掠龙女王", kind="rare", lvl=50, fam=0, zones={[1449]={{64.6,64.6}}} },
    [6582] = { name="萨瓦丝女王", kind="rare", lvl=54, fam=0, zones={[1449]={{46.8,84.6}}} },
    [6583] = { name="格鲁夫", kind="rare", lvl=57, fam=0, zones={[1449]={{32.6,71.4}}} },
    [6584] = { name="暴龙之王摩什", kind="rare", lvl=60, fam=0, zones={[1449]={{32.0,35.2}}} },
    [6585] = { name="乌卡洛克", kind="rare", lvl=52, maxLvl=53, fam=9, zones={[1449]={{68.6,14.0}}} },
    [6646] = { name="长者莫诺斯", kind="rare", lvl=54, fam=0, zones={[1447]={{72.2,26.4}}} },
    [6647] = { name="玛济斯·鹰盔", kind="rare", lvl=52, fam=0, zones={[1447]={{59.4,31.4}}} },
    [6648] = { name="安提里奥斯", kind="rare", lvl=50, fam=0, zones={[1447]={{50.2,28.6}}} },
    [6649] = { name="瑟丝彼拉", kind="rare", lvl=51, fam=0, zones={[1447]={{36.8,54.4}}} },
    [6650] = { name="方弗罗将军", kind="rare", lvl=51, fam=0, zones={[1447]={{41.6,53.0}}} },
    [6651] = { name="拉格罗尔", kind="rare", lvl=50, fam=0, zones={[1447]={{38.4,32.6}}} },
    [6652] = { name="菲达雷德", kind="rare", lvl=52, fam=0, zones={[1447]={{61.8,23.8}}} },
    [7015] = { name="残忍的弗拉格莫克", kind="rare", lvl=16, fam=0, zones={[1439]={{37.4,61.8}}} },
    [7016] = { name="薇丝普拉", kind="rare", lvl=22, fam=0, zones={[1439]={{59.2,22.0}}} },
    [7017] = { name="辛斯雷尔", kind="rare", lvl=16, fam=0, zones={[1439]={{56.2,35.0}}} },
    [7057] = { name="挖掘专家舒尔弗拉格", kind="rare", lvl=38, fam=0, zones={[1418]={{39.4,19.2}}} },
    [7104] = { name="迪塞库斯", kind="rare", lvl=56, fam=0, zones={[1448]={{58.2,17.8}}} },
    [7137] = { name="伊姆拉图斯", kind="rare", lvl=56, fam=0, zones={[1448]={{43.4,40.2}}} },
    [7846] = { name="吞噬者特雷姆斯", kind="rare", lvl=60, fam=0, zones={[1419]={{54.2,34.2}}} },
    [7895] = { name="布拉德雷大使", kind="rare", lvl=36, fam=0, zones={[1413]={{48.4,95.4}}} },
    [8199] = { name="克莱吉拉克", kind="rare", lvl=45, fam=0, zones={[1446]={{42.4,23.0}}} },
    [8200] = { name="唤沙者辛萨拉", kind="rare", lvl=46, fam=0, zones={[1446]={{40.0,28.4}}} },
    [8201] = { name="失落者奥姆高尔", kind="rare", lvl=50, fam=0, zones={[1446]={{44.2,64.2}}} },
    [8202] = { name="疯狂的塞科洛克", kind="rare", lvl=48, fam=0, zones={[1446]={{44.8,66.2}}} },
    [8203] = { name="克雷格·尼哈鲁", kind="rare", lvl=47, fam=0, zones={[1446]={{74.4,46.2}}} },
    [8204] = { name="吞噬者索利德", kind="rare", lvl=50, fam=0, zones={[1446]={{32.6,44.2}}} },
    [8205] = { name="贪婪的哈尔卡", kind="rare", lvl=50, fam=0, zones={[1446]={{56.4,72.0}}} },
    [8206] = { name="Soul of Tanaris", kind="rare", lvl=51, fam=0, zones={[1446]={{53.0,45.6}}} },
    [8207] = { name="巨型火鸟", kind="rare", lvl=46, fam=7, zones={[1446]={{47.0,36.4}}} },
    [8208] = { name="残忍的疱爪土狼", kind="rare", lvl=43, fam=25, zones={[1446]={{52.4,32.8}}} },
    [8210] = { name="锋爪", kind="rare", lvl=44, fam=0, zones={[1425]={{36.0,51.6}}} },
    [8211] = { name="海崖奔跳者", kind="rare", lvl=42, fam=1, zones={[1425]={{20.4,51.6}}} },
    [8212] = { name="雷克", kind="rare", lvl=49, fam=0, zones={[1425]={{50.0,46.6}}} },
    [8213] = { name="铁背龟", kind="rare", lvl=51, fam=21, zones={[1425]={{77.2,64.6}}} },
    [8214] = { name="加林德·夏龙", kind="rare", lvl=49, fam=0, zones={[1425]={{30.8,47.4}}} },
    [8215] = { name="格瑞姆格斯", kind="rare", lvl=50, fam=0, zones={[1425]={{70.0,52.6}}} },
    [8216] = { name="狂暴者雷瑟罗克", kind="rare", lvl=48, fam=0, zones={[1425]={{47.6,65.4}}} },
    [8217] = { name="附魔师米瑟雷希斯", kind="rare", lvl=52, fam=0, zones={[1425]={{60.8,77.4}}} },
    [8218] = { name="漫步者维瑟哈特", kind="rare", lvl=45, fam=0, zones={[1425]={{34.4,72.2}}} },
    [8219] = { name="祖拉雷克", kind="rare", lvl=43, fam=0, zones={[1425]={{23.5,58.0}}} },
    [8277] = { name="雷克提拉克", kind="rare", lvl=48, fam=3, zones={[1427]={{52.6,67.2}}} },
    [8278] = { name="斯莫达尔", kind="rare", lvl=50, fam=0, zones={[1427]={{29.2,60.8}}} },
    [8279] = { name="未完善的作战傀儡", kind="rare", lvl=46, fam=0, zones={[1427]={{34.6,49.6}}} },
    [8280] = { name="夏雷纳尔", kind="rare", lvl=47, fam=0, zones={[1427]={{60.4,52.4}}} },
    [8281] = { name="斯卡尔德", kind="rare", lvl=49, fam=0, zones={[1427]={{52.2,45.2}}} },
    [8282] = { name="玛斯托格", kind="rare", lvl=51, fam=0, zones={[1427]={{14.6,37.0}}} },
    [8283] = { name="奴隶主托恩·黑心", kind="rare", lvl=50, fam=0, zones={[1427]={{42.2,33.0}}} },
    [8296] = { name="扭曲者莫吉尔", kind="rare", lvl=48, fam=0, zones={[1419]={{43.0,14.0}}} },
    [8297] = { name="顽强的玛古诺斯", kind="rare", lvl=56, fam=0, zones={[1419]={{47.4,40.6}}} },
    [8298] = { name="先知阿库巴尔", kind="rare", lvl=54, fam=0, zones={[1419]={{52.8,49.6}}} },
    [8299] = { name="斯比弗雷尔", kind="rare", lvl=52, fam=7, zones={[1419]={{59.4,39.6}}} },
    [8300] = { name="毁灭", kind="rare", lvl=51, fam=25, zones={[1419]={{57.4,36.4}}} },
    [8301] = { name="掠夺者科拉克", kind="rare", lvl=53, fam=20, zones={[1419]={{53.2,36.0}}} },
    [8302] = { name="死眼", kind="rare", lvl=49, fam=0, zones={[1419]={{45.4,23.4}}} },
    [8303] = { name="格朗特", kind="rare", lvl=50, fam=5, zones={[1419]={{57.8,28.0}}} },
    [8304] = { name="德雷斯克恩", kind="rare", lvl=57, fam=0, zones={[1419]={{43.2,37.4}}} },
    [8503] = { name="吉波维特", kind="rare", lvl=11, fam=0, zones={[1426]={{24.2,43.4}}} },
    [8660] = { name="伊夫卡尔", kind="rare", lvl=48, fam=0, zones={[1447]={{22.4,55.6}}} },
    [8923] = { name="无敌的潘佐尔", kind="rare", lvl=57, fam=0, zones=nil },
    [8924] = { name="贝哈默斯", kind="rare", lvl=50, fam=0, zones=nil },
    [8976] = { name="赫玛图斯", kind="rare", lvl=60, fam=0, zones={[1428]={{25.6,53.0}}} },
    [8978] = { name="萨里斯·巴加尔", kind="rare", lvl=57, fam=0, zones={[1428]={{59.2,38.0}}} },
    [8979] = { name="格鲁克拉什", kind="rare", lvl=59, fam=0, zones={[1428]={{40.0,34.7}}} },
    [8981] = { name="失控的掠夺者", kind="rare", lvl=56, fam=0, zones={[1428]={{87.2,43.0}}} },
    [9217] = { name="尖石首席法师", kind="rare", lvl=58, fam=0, zones=nil },
    [9218] = { name="尖石统帅", kind="rare", lvl=58, fam=0, zones=nil },
    [9219] = { name="尖石屠夫", kind="rare", lvl=57, fam=0, zones=nil },
    [9596] = { name="班诺克·巨斧", kind="rare", lvl=59, fam=0, zones=nil },
    [9602] = { name="哈克佐尔", kind="rare", lvl=54, fam=0, zones={[1428]={{81.2,44.6}}} },
    [9604] = { name="高戈诺奇", kind="rare", lvl=54, fam=0, zones={[1428]={{79.0,44.4}}} },
    [9718] = { name="霍克·巴什古德", kind="rare", lvl=59, fam=0, zones=nil },
    [10077] = { name="死亡之喉", kind="rare", lvl=53, fam=1, zones={[1428]={{86.4,50.0}}} },
    [10078] = { name="特罗斯巴克", kind="rare", lvl=55, fam=0, zones={[1428]={{51.2,41.6}}} },
    [10080] = { name="杉达尔·沙掠者", kind="rare", lvl=45, fam=0, zones=nil },
    [10081] = { name="灰尘怨灵", kind="rare", lvl=45, fam=0, zones=nil },
    [10082] = { name="泽雷利斯", kind="rare", lvl=45, fam=0, zones=nil },
    [10119] = { name="沃尔查", kind="rare", lvl=60, fam=0, zones={[1428]={{86.0,45.2}},[1433]={{45.6,21.2}}} },
    [10196] = { name="科巴塔恩将军", kind="rare", lvl=57, fam=0, zones={[1452]={{57.8,49.4}}} },
    [10197] = { name="嚎叫者米基尔", kind="rare", lvl=55, fam=0, zones={[1452]={{39.2,37.8}}} },
    [10198] = { name="劫掠者卡苏克", kind="rare", lvl=60, fam=0, zones={[1452]={{63.2,70.0}}} },
    [10199] = { name="雪爪灰熊怪", kind="rare", lvl=59, fam=0, zones={[1452]={{67.8,37.4}}} },
    [10200] = { name="拉克西里", kind="rare", lvl=57, fam=2, zones={[1452]={{52.0,14.0}}}, note="冬泉谷稀有蓝虎" },
    [10201] = { name="赫达琳", kind="rare", lvl=61, fam=0, zones={[1452]={{54.0,84.6}}} },
    [10202] = { name="埃苏罗斯", kind="rare", lvl=59, fam=0, zones={[1452]={{61.2,42.8}}} },
    [10263] = { name="燃烧地狱卫士", kind="rare", lvl=56, maxLvl=57, fam=0, zones=nil },
    [10356] = { name="贝恩", kind="rare", lvl=10, fam=0, zones={[1420]={{46.6,51.4}}} },
    [10357] = { name="毒针雷萨恩", kind="rare", lvl=11, fam=0, zones={[1420]={{55.6,61.0}}} },
    [10358] = { name="菲林森特的阴影", kind="rare", lvl=12, fam=0, zones={[1420]={{76.8,60.2}}} },
    [10359] = { name="瑟斯库克", kind="rare", lvl=13, fam=3, zones={[1420]={{89.2,47.4}}} },
    [10376] = { name="水晶之牙", kind="rare", lvl=60, fam=0, zones=nil },
    [10393] = { name="斯库尔", kind="rare", lvl=58, fam=0, zones=nil },
    [10509] = { name="杰德", kind="rare", lvl=59, fam=0, zones=nil },
    [10558] = { name="弗雷斯特恩", kind="rare", lvl=57, fam=0, zones=nil },
    [10559] = { name="薇丝比娅", kind="rare", lvl=22, fam=0, zones={[1440]={{12.4,19.6}}} },
    [10584] = { name="乌洛克", kind="rare", lvl=60, fam=0, zones=nil },
    [10639] = { name="洛吉什", kind="rare", lvl=25, fam=0, zones={[1440]={{36.4,35.2}}} },
    [10640] = { name="橡爪", kind="rare", lvl=27, fam=0, zones={[1440]={{53.4,62.4}}} },
    [10641] = { name="钳枝沼泽兽", kind="rare", lvl=25, fam=0, zones={[1440]={{45.8,46.4}}} },
    [10642] = { name="埃卡洛姆", kind="rare", lvl=27, fam=0, zones={[1440]={{48.6,69.8}}} },
    [10643] = { name="玛戈芬", kind="rare", lvl=23, fam=0, zones={[1440]={{20.0,42.6}}} },
    [10644] = { name="迷雾嚎叫者", kind="rare", lvl=22, fam=1, zones={[1440]={{22.2,29.4}}} },
    [10647] = { name="拉兹王子", kind="rare", lvl=32, fam=0, zones={[1440]={{78.8,45.4}}} },
    [10808] = { name="悲惨的提米", kind="rare", lvl=58, fam=0, zones=nil },
    [10809] = { name="石脊", kind="rare", lvl=60, fam=0, zones=nil },
    [10817] = { name="杜甘·蛮锤", kind="rare", lvl=55, fam=0, zones={[1423]={{29.8,80.4}}} },
    [10820] = { name="瑞格雷沃公爵", kind="rare", lvl=45, fam=0, zones={[1423]={{33.2,18.8}}} },
    [10821] = { name="腐烂者海德姆什", kind="rare", lvl=57, fam=0, zones={[1423]={{57.9,41.0}}} },
    [10822] = { name="塔雷什森", kind="rare", lvl=58, fam=0, zones={[1423]={{67.4,21.4}}} },
    [10823] = { name="祖布林·扭枝", kind="rare", lvl=59, fam=0, zones={[1423]={{71.6,16.4}}} },
    [10824] = { name="游侠之王霍克斯比尔", kind="rare", lvl=60, fam=0, zones={[1423]={{52.4,17.6}}} },
    [10825] = { name="僵硬的吉斯", kind="rare", lvl=56, fam=0, zones={[1423]={{59.8,53.4}}} },
    [10826] = { name="黑暗镰刀", kind="rare", lvl=57, fam=0, zones={[1423]={{37.0,26.4}}} },
    [10827] = { name="亡语者塞伦德", kind="rare", lvl=56, fam=0, zones={[1423]={{40.8,50.6}}} },
    [10828] = { name="阿比迪斯将军", kind="rare", lvl=59, fam=0, zones={[1423]={{85.4,84.6}}} },
    [11383] = { name="高阶祭司海瓦纳", kind="rare", lvl=57, fam=0, zones={[1434]={{51.4,18.2}}} },
    [11447] = { name="姆斯高格", kind="rare", lvl=60, fam=0, zones={[1444]={{62.6,30.0}}} },
    [11497] = { name="拉扎尔", kind="rare", lvl=60, fam=0, zones={[1444]={{62.4,30.1}}} },
    [11498] = { name="无敌的斯卡尔", kind="rare", lvl=58, fam=0, zones={[1444]={{62.4,30.0}}} },
    [11688] = { name="被诅咒的半人马", kind="rare", lvl=43, fam=0, zones={[1443]={{29.6,62.4}}} },
    [11921] = { name="贝瑟莱斯", kind="tame", lvl=21, fam=3, zones={[1442]={{54.0,52.5}}}, note="石爪山21级精英蜘蛛王，郝无聊进阶首选" },
    [12037] = { name="乌索洛克", kind="rare", lvl=31, fam=4, zones={[1440]={{84.2,56.0}}} },
    [12116] = { name="艾露恩的女祭司", kind="rare", lvl=1, fam=0, zones=nil },
    [12237] = { name="收割者麦什洛克", kind="rare", lvl=48, fam=0, zones=nil },
    [12431] = { name="血牙狼人", kind="rare", lvl=13, fam=1, zones={[1421]={{50.4,18.8}}} },
    [12432] = { name="维斯迦尔", kind="rare", lvl=14, fam=4, zones={[1421]={{54.2,60.4}}}, note="银松14级稀有银英熊，郝漂亮首选！" },
    [12433] = { name="克雷希斯", kind="rare", lvl=15, fam=3, zones={[1421]={{34.7,10.1}}}, note="银松15级稀有暗网蛛，郝无聊首选！" },
    [13896] = { name="鳞须海龟", kind="rare", lvl=52, fam=0, zones={[1447]={{54.2,48.6}}} },
    [14221] = { name="格拉维斯·斯里诺特", kind="rare", lvl=36, fam=0, zones={[1416]={{59.6,44.4}}} },
    [14222] = { name="阿拉加", kind="rare", lvl=35, fam=2, zones={[1416]={{38.0,90.3}}} },
    [14223] = { name="暴躁的本希", kind="rare", lvl=32, fam=21, zones={[1416]={{30.4,37.0}}} },
    [14224] = { name="7:XT", kind="rare", lvl=41, fam=0, zones={[1418]={{29.6,68.2}}} },
    [14225] = { name="凯雷恩王子", kind="rare", lvl=33, fam=0, zones={[1443]={{76.2,18.4}}} },
    [14226] = { name="卡斯克", kind="rare", lvl=40, fam=0, zones={[1443]={{51.8,77.4}}} },
    [14227] = { name="西斯普拉克", kind="rare", lvl=37, fam=0, zones={[1443]={{45.4,52.4}}} },
    [14228] = { name="基格勒尔", kind="rare", lvl=34, fam=25, zones={[1443]={{61.0,23.2}}} },
    [14229] = { name="可憎的滑刃纳迦", kind="rare", lvl=35, fam=0, zones={[1443]={{29.8,14.4}}} },
    [14230] = { name="贼眼", kind="rare", lvl=38, fam=0, zones={[1445]={{59.4,9.6}}} },
    [14231] = { name="咆哮者杜格斯", kind="rare", lvl=37, fam=0, zones={[1445]={{39.6,19.0}}} },
    [14232] = { name="达尔特", kind="rare", lvl=38, fam=11, zones={[1445]={{47.0,18.3}}} },
    [14233] = { name="雷普斯凯尔", kind="rare", lvl=39, fam=6, zones={[1445]={{46.4,54.8}}} },
    [14234] = { name="哈尤克", kind="rare", lvl=41, fam=27, zones={[1445]={{53.4,65.4}}} },
    [14235] = { name="腐烂者", kind="rare", lvl=43, fam=0, zones={[1445]={{52.4,54.2}}} },
    [14236] = { name="安戈雷尔", kind="rare", lvl=44, fam=0, zones={[1445]={{56.0,61.2}}} },
    [14237] = { name="泥浆虫", kind="rare", lvl=42, fam=0, zones={[1445]={{36.6,62.6}}} },
    [14266] = { name="纺织者杉达", kind="rare", lvl=19, fam=3, zones={[1432]={{77.8,52.2}}} },
    [14267] = { name="摧毁者埃摩戈", kind="rare", lvl=19, fam=0, zones={[1432]={{70.4,24.4}}} },
    [14268] = { name="康达尔", kind="rare", lvl=15, maxLvl=16, fam=7, zones={[1432]={{77.4,73.4}}} },
    [14269] = { name="搜寻者埃库隆", kind="rare", lvl=21, fam=0, zones={[1433]={{53.6,56.3}}} },
    [14270] = { name="斯奎迪克", kind="rare", lvl=19, fam=0, zones={[1433]={{39.0,52.7}}} },
    [14271] = { name="雷布查斯", kind="rare", lvl=17, fam=0, zones={[1433]={{24.5,83.3}}} },
    [14272] = { name="斯纳弗莱尔", kind="rare", lvl=18, fam=0, zones={[1433]={{38.6,31.6}}} },
    [14273] = { name="波德哈特", kind="rare", lvl=25, fam=0, zones={[1433]={{87.4,67.4}}} },
    [14275] = { name="塔尔玛·雷矛", kind="rare", lvl=28, fam=0, zones={[1424]={{70.5,78.2}}} },
    [14276] = { name="斯卡基尔", kind="rare", lvl=30, fam=0, zones={[1424]={{24.7,66.5}}} },
    [14277] = { name="塞菲莉斯", kind="rare", lvl=33, fam=0, zones={[1424]={{60.6,75.2}}} },
    [14278] = { name="洛巴尔克", kind="rare", lvl=28, fam=0, zones={[1424]={{63.8,60.8}}} },
    [14279] = { name="克雷普塞斯", kind="rare", lvl=24, fam=3, zones={[1424]={{34.4,57.4}}} },
    [14280] = { name="萨姆拉斯", kind="rare", lvl=27, fam=4, zones={[1424]={{86.2,38.8}}} },
    [14281] = { name="流血者吉米", kind="rare", lvl=23, fam=0, zones={[1416]={{59.0,68.4}}} },
    [14339] = { name="死亡之嚎", kind="rare", lvl=49, fam=1, zones={[1448]={{49.4,78.8}}} },
    [14340] = { name="奥辛尔·灵息", kind="rare", lvl=54, fam=0, zones={[1448]={{41.2,85.4}}} },
    [14342] = { name="拉吉波尔", kind="rare", lvl=51, fam=0, zones={[1448]={{48.2,92.2}}} },
    [14343] = { name="智者奥尔姆", kind="rare", lvl=52, fam=0, zones={[1448]={{56.4,21.6}}} },
    [14344] = { name="莫戈雷斯", kind="rare", lvl=50, fam=4, zones={[1448]={{43.6,77.6}}} },
    [14345] = { name="欧加尔", kind="rare", lvl=51, fam=0, zones={[1448]={{42.2,48.6}}} },
    [14424] = { name="米尔洛", kind="rare", lvl=25, fam=0, zones={[1437]={{20.6,33.2}}} },
    [14425] = { name="纳博恩", kind="rare", lvl=24, fam=0, zones={[1437]={{38.6,29.9}}} },
    [14426] = { name="哈尔伯·邪泉", kind="rare", lvl=27, fam=0, zones={[1441]={{34.4,30.6}}} },
    [14427] = { name="吉比斯尼克", kind="rare", lvl=28, fam=0, zones={[1441]={{56.6,50.0}}} },
    [14428] = { name="乌鲁森", kind="rare", lvl=7, fam=0, zones={[1438]={{67.3,58.7}}} },
    [14429] = { name="格雷莫尔", kind="rare", lvl=11, fam=0, zones={[1438]={{40.8,79.2}}} },
    [14430] = { name="暮色巡游者", kind="rare", lvl=9, fam=2, zones={[1438]={{58.0,76.4}}} },
    [14431] = { name="愤怒的谢尔达", kind="rare", lvl=8, fam=0, zones={[1438]={{36.4,38.8}}} },
    [14432] = { name="瑟雷基尔", kind="rare", lvl=6, fam=0, zones={[1438]={{51.6,50.4}}} },
    [14433] = { name="斯拉丁", kind="rare", lvl=30, fam=0, zones={[1437]={{13.4,68.2}}} },
    [14445] = { name="维尔玛克将军", kind="rare", lvl=45, fam=0, zones={[1435]={{76.0,45.0}}} },
    [14446] = { name="芬加特", kind="rare", lvl=43, fam=0, zones={[1435]={{63.6,86.4}}} },
    [14447] = { name="基摩里安", kind="rare", lvl=43, fam=0, zones={[1435]={{93.6,51.2}}} },
    [14448] = { name="摩塔索恩", kind="rare", lvl=42, fam=0, zones={[1435]={{22.8,41.3}}} },
    [14454] = { name="烈风掠夺者", kind="rare", lvl=60, fam=0, zones={[1451]={{26.6,26.2}}} },
    [14457] = { name="泰比斯蒂亚公主", kind="rare", lvl=60, fam=0, zones={[1452]={{54.4,42.4}}} },
    [14461] = { name="火焰男爵查尔", kind="rare", lvl=58, fam=0, zones={[1449]={{46.2,52.4}}} },
    [14464] = { name="阿瓦兰奇奥", kind="rare", lvl=58, fam=0, zones={[1447]={{76.0,18.2}}} },
    [14471] = { name="瑟提斯", kind="rare", lvl=61, fam=0, zones={[1451]={{22.6,85.2}}} },
    [14472] = { name="格雷瑟尔", kind="rare", lvl=57, fam=3, zones={[1451]={{41.0,56.6}}} },
    [14473] = { name="拉普雷斯", kind="rare", lvl=60, fam=0, zones={[1451]={{57.6,82.4}}} },
    [14474] = { name="苏尔拉", kind="rare", lvl=59, fam=0, zones={[1451]={{23.4,62.4}}} },
    [14475] = { name="雷克斯·亚希尔", kind="rare", lvl=57, fam=0, zones={[1451]={{47.4,25.8}}} },
    [14476] = { name="克里拉克", kind="rare", lvl=56, fam=20, zones={[1451]={{65.4,33.2}}} },
    [14477] = { name="格鲁布索尔", kind="rare", lvl=58, fam=0, zones={[1451]={{40.2,75.0}}} },
    [14478] = { name="哈瑞坎尼安", kind="rare", lvl=58, fam=0, zones={[1451]={{23.0,18.4}}} },
    [14479] = { name="暮光之王艾沃兰", kind="rare", lvl=60, fam=0, zones={[1451]={{33.8,42.6}}} },
    [14487] = { name="戈鲁格尔", kind="rare", lvl=37, fam=0, zones={[1434]={{34.6,22.6}}} },
    [14488] = { name="罗洛克", kind="rare", lvl=38, fam=0, zones={[1434]={{36.4,27.4}}} },
    [14490] = { name="瑞帕", kind="rare", lvl=44, fam=0, zones={[1434]={{25.2,70.8}}} },
    [14491] = { name="科尔摩克", kind="rare", lvl=42, fam=9, zones={[1434]={{33.8,64.6}}} },
    [14492] = { name="维里弗尼克斯", kind="rare", lvl=42, fam=0, zones={[1434]={{35.6,55.6}}} },
    [203079] = { name="Wandering Swordsman", kind="rare", lvl=0, fam=0, zones={[1412]={{38.2,54.2}},[1420]={{79.4,64.4}},[1426]={{53.6,47.6}},[1429]={{38.6,75.4}},[1438]={{39.6,37.6}}} },
    [204070] = { name="Timber", kind="rare", lvl=0, fam=0, zones={[1411]={{67.4,87.8}},[1426]={{42.2,35.4}}} },
    [205382] = { name="Mokwa", kind="rare", lvl=0, fam=0, zones={[1412]={{35.8,57.2}}} },
    [208124] = { name="Raluk", kind="rare", lvl=0, fam=0, zones={[1411]={{68.4,71.4}}} },
    [208812] = { name="Jorul", kind="rare", lvl=0, fam=0, zones={[1426]={{37.4,42.6}}} },
    [208841] = { name="Revered Champion", kind="rare", lvl=0, fam=0, zones={[1428]={{39.6,28.6}}} },
    [208845] = { name="Par'kourc", kind="rare", lvl=0, fam=0, zones={[1433]={{66.0,58.0}}} },
    [208846] = { name="Sun Admirer", kind="rare", lvl=0, fam=0, zones={[1446]={{52.4,45.0}}} },
    [208847] = { name="The Snatcher", kind="rare", lvl=0, fam=0, zones={[1436]={{43.2,70.2}}} },
    [209742] = { name="Desert Mirage", kind="rare", lvl=0, fam=0, zones={[1413]={{57.6,38.4}}} },
    [209928] = { name="Mowgh", kind="rare", lvl=0, fam=0, zones={[1438]={{47.4,32.4}}} },
    [210107] = { name="Kackle", kind="rare", lvl=0, fam=0, zones={[1432]={{54.2,55.2}}} },
    [211951] = { name="Koartul", kind="rare", lvl=0, fam=0, zones={[1424]={{61.0,33.6}}} },
    [211965] = { name="Carrodin", kind="rare", lvl=0, fam=0, zones={[1437]={{47.2,64.8}}} },
    [214456] = { name="Dro'zem the Blasphemous", kind="rare", lvl=0, fam=0, zones={[1433]={{62.6,44.2}}} },
    [217836] = { name="Needletooth", kind="rare", lvl=0, fam=0, zones={[1417]={{67.6,65.6}}} },
    [218273] = { name="Wandering Swordsman", kind="rare", lvl=0, fam=0, zones={[1418]={{24.0,58.6}}} },
    [221333] = { name="Doomkin", kind="rare", lvl=0, fam=0, zones={[1425]={{56.6,43.4}}} },
    [222243] = { name="Zopilote", kind="rare", lvl=0, fam=0, zones={[1446]={{47.5,31.8}}} },
    [222726] = { name="Tyrant of the Hive", kind="rare", lvl=0, fam=0, zones={[1444]={{77.8,62.2}}} },
    [224965] = { name="Khonsu", kind="rare", lvl=0, fam=0, zones={[1451]={{11.8,95.0}}} },
    [228611] = { name="Wandering Swordsman", kind="rare", lvl=0, fam=0, zones={[1451]={{40.6,65.2}}} },
    [228721] = { name="Lieutenant Skarresh", kind="rare", lvl=0, fam=0, zones={[1427]={{43.2,34.0}}} },
    [228728] = { name="Flamebringer Kelris", kind="rare", lvl=0, fam=0, zones={[1427]={{14.4,40.2}}} },
    [228814] = { name="Arcterris", kind="rare", lvl=0, fam=0, zones={[1452]={{63.6,17.8}}} },
    [228969] = { name="Lord Gazzran", kind="rare", lvl=0, fam=0, zones={[1427]={{37.2,67.8}}} },
    [228970] = { name="Galenges", kind="rare", lvl=0, fam=0, zones={[1427]={{23.4,76.2}}} },
    [243046] = { name="Scarlet Captain", kind="rare", lvl=0, fam=0, zones={[1423]={{67.4,83.2}}} },
    [243893] = { name="High General Abbendis", kind="rare", lvl=0, fam=0, zones={[1423]={{80.0,74.0}}} },
    [247032] = { name="Lyn the Ignored", kind="rare", lvl=0, fam=0, zones={[1416]={{21.7,68.3}}} },
    [249226] = { name="Death Wailer", kind="rare", lvl=0, fam=0, zones={[2482]={{23.6,54.8}}} },
    [249238] = { name="Legion Hulk", kind="rare", lvl=0, fam=0, zones={[2482]={{60.6,36.2}}} },
    [250936] = { name="Den'dralass", kind="rare", lvl=0, fam=0, zones={[2521]={{61.2,37.2}}} },
    [255183] = { name="Jezerelle the Swaying", kind="rare", lvl=0, fam=0, zones={[2482]={{48.0,31.0}}} },
    [255887] = { name="Slydris", kind="rare", lvl=0, fam=0, zones={[2521]={{50.2,51.0}}} },
    [256028] = { name="The Lost One", kind="rare", lvl=0, fam=0, zones={[2521]={{52.0,46.4}}} },
    [256410] = { name="Reginald Holmsby", kind="rare", lvl=0, fam=0, zones={[2548]={{46.2,82.2}}} },
    [256492] = { name="Fernfeather", kind="rare", lvl=10, fam=12, zones={[2521]={{48.0,85.4}}} },
    [256830] = { name="Bannerwing Survivor", kind="rare", lvl=0, fam=0, zones={[2482]={{71.8,54.2}}} },
    [256892] = { name="Kargra the Blind", kind="rare", lvl=0, fam=0, zones={[2548]={{26.6,47.8}}} },
    [257034] = { name="Mad Marrius", kind="rare", lvl=0, fam=0, zones={[2548]={{45.4,56.0}}} },
    [258032] = { name="Twilight Forgemaster", kind="rare", lvl=0, fam=0, zones={[2548]={{28.9,45.6}}} },
    [259385] = { name="Tel'daeor the Stormspeaker", kind="rare", lvl=0, fam=0, zones={[2521]={{66.0,53.8}}} },
    [259388] = { name="Mystmane", kind="rare", lvl=13, fam=4, zones={[2521]={{60.2,34.6}}} },
    [259394] = { name="Snapbeak the Quick", kind="rare", lvl=0, fam=0, zones={[2521]={{34.7,57.9}}} },
    [259398] = { name="Galemender Delanea", kind="rare", lvl=0, fam=0, zones={[2521]={{62.4,62.0}}} },
    [259758] = { name="Gul'gash", kind="rare", lvl=0, fam=0, zones={[2548]={{84.3,28.3}}} },
    [259801] = { name="Mosh'gra", kind="rare", lvl=0, fam=0, zones={[2548]={{62.8,36.0}}} },
    [260823] = { name="Overseer Myoleth", kind="rare", lvl=0, fam=0, zones={[2482]={{51.4,72.6}}} },
    [263141] = { name="Scaldaron", kind="rare", lvl=0, fam=0, zones={[2548]={{30.7,72.4}}} },
    [263935] = { name="Old Rusthowl", kind="rare", lvl=0, fam=0, zones={[2482]={{54.0,68.8}}} },
    [-1002] = { name="布鲁兹", kind="danger", lvl=20, fam=0, zones={[1413]={{63.5,38.2}}}, note="《无限》棘齿城海钓悬赏Boss！" },
    [-1001] = { name="噬灭者乔拉鲁克", kind="danger", lvl=21, fam=0, zones={[1413]={{58.8,26.8}}}, note="《无限》荆棘岭五倍体型野猪人Boss！" },
    [268558] = { name="查库亚克", kind="tame", lvl=6, fam=1, zones={[1412]={{52.0,60.0}}}, note="《无限》莫高雷新增凶猛母狼" },
    [271080] = { name="Blightsculler", kind="rare", lvl=0, fam=0, zones={[1420]={{17.0,54.4}}} },
    [274300] = { name="Coldrasp", kind="rare", lvl=12, fam=1, zones={[1420]={{17.8,68.4}}} },
    [276061] = { name="Decrepit Harvester", kind="rare", lvl=0, fam=0, zones={[1420]={{53.2,57.4}}} },
    [276089] = { name="The Condemned One", kind="rare", lvl=0, fam=0, zones={[1420]={{67.8,48.4}}} },
    [276099] = { name="Wrathvine", kind="rare", lvl=0, fam=0, zones={[1438]={{53.4,70.4}}} },
    [276101] = { name="Nightscreech", kind="rare", lvl=10, fam=26, zones={[1438]={{40.1,54.9}}} },
    [276105] = { name="Stormherald Ukta", kind="rare", lvl=0, fam=0, zones={[1412]={{60.2,58.6}}} },
    [276108] = { name="Thornstarter Igleg", kind="rare", lvl=0, fam=0, zones={[1412]={{59.3,31.1}}} },
    [276109] = { name="Snarlsnout", kind="rare", lvl=0, fam=0, zones={[1412]={{33.0,63.8}}} },
    [276111] = { name="Ghostfang", kind="rare", lvl=10, fam=2, zones={[1426]={{80.6,47.0}}} },
    [276180] = { name="Elder Finseer", kind="rare", lvl=0, fam=0, zones={[1429]={{80.2,55.7}}} },
    [276189] = { name="Matriarch Bristlefur", kind="rare", lvl=10, fam=4, zones={[1429]={{59.4,80.0}}} },
    [276194] = { name="Dustwind Eggtender", kind="rare", lvl=0, fam=0, zones={[1411]={{51.6,20.0}}} },
    [276198] = { name="Shal'ma", kind="rare", lvl=9, fam=2, zones={[1411]={{60.4,89.4}}} },
}

ns.NAME_TO_MOBS = {}
ns.ZONE_TO_MOBS = {}

function ns:RebuildNameIndex()
    wipe(self.NAME_TO_MOBS)
    wipe(self.ZONE_TO_MOBS)
    local seenPerZoneName = {}
    for npcID, entry in pairs(self.MOB_DB) do
        entry.id = npcID
        local list = self.NAME_TO_MOBS[entry.name]
        if not list then
            list = {}
            self.NAME_TO_MOBS[entry.name] = list
        end
        list[#list + 1] = entry
        if entry.zones then
            for zid, pts in pairs(entry.zones) do
                seenPerZoneName[zid] = seenPerZoneName[zid] or {}
                if not seenPerZoneName[zid][entry.name] then
                    seenPerZoneName[zid][entry.name] = true
                    local zlist = self.ZONE_TO_MOBS[zid]
                    if not zlist then
                        zlist = {}
                        self.ZONE_TO_MOBS[zid] = zlist
                    end
                    zlist[#zlist + 1] = { entry = entry, coords = pts }
                end
            end
        end
    end
    for _, zlist in pairs(self.ZONE_TO_MOBS) do
        table.sort(zlist, function(a, b)
            local la = (a.entry.lvl and a.entry.lvl > 0) and a.entry.lvl or 99
            local lb = (b.entry.lvl and b.entry.lvl > 0) and b.entry.lvl or 99
            if la ~= lb then return la < lb end
            return (a.entry.id or 0) < (b.entry.id or 0)
        end)
    end
    if self.db and self.db.learnedRares then
        for name, learned in pairs(self.db.learnedRares) do
            if not self.NAME_TO_MOBS[name] then
                self.NAME_TO_MOBS[name] = { learned }
            end
        end
    end
end

function ns:GetZoneRares(uiMapID)
    if not uiMapID then return nil end
    return self.ZONE_TO_MOBS[uiMapID]
end

function ns:HasSeenMobName(name)
    if not name or not self.db or not self.db.history then return false end
    for _, h in ipairs(self.db.history) do
        if h.name == name then
            return true
        end
    end
    return false
end

function ns:IsMobActuallyDangerous(mobLvl)
    local myLvl = UnitLevel("player") or 16
    if mobLvl == -1 then
        return true -- 骷髅级 (??) 必属高危
    end
    if not mobLvl or mobLvl <= 0 then
        return false
    end
    -- 仅当精英怪等级至少高出玩家当前等级 3 级（橙/红压制）才构成真正威胁
    return mobLvl >= (myLvl + 3)
end

function ns:GetEffectiveKind(entry, liveLevel)
    if not entry then
        return nil
    end
    if entry.kind ~= "danger" then
        return entry.kind
    end
    local checkLvl = (liveLevel and liveLevel ~= 0) and liveLevel or entry.lvl
    if self:IsMobActuallyDangerous(checkLvl) then
        return "danger"
    end
    -- 玩家等级已经追上或反超该怪：若本身是稀有精英则降级为普通稀有提醒，否则不再拉高危警报
    if entry.isRare then
        return "rare"
    end
    return nil
end

function ns:MatchMobByName(name, uiMapID)
    local list = self.NAME_TO_MOBS[name]
    if not list then return nil end
    if uiMapID then
        for _, e in ipairs(list) do
            if not e.zones or e.zones[uiMapID] then
                return e
            end
        end
        return nil
    end
    return list[1]
end

function ns:GetPetFamilyInfo(info)
    if info.creatureFamily and self.PET_FAMILIES_BY_NAME[info.creatureFamily] then
        return self.PET_FAMILIES_BY_NAME[info.creatureFamily]
    end
    local dbEntry = (info.npcID and self.MOB_DB) and self.MOB_DB[info.npcID] or nil
    if dbEntry and dbEntry.name == info.name and dbEntry.fam and dbEntry.fam > 0 then
        return self.PET_FAMILIES_BY_ID[dbEntry.fam]
    end
    return nil
end

function ns:FormatHunterAdvice(info)
    local dbEntry = (info.npcID and self.MOB_DB) and self.MOB_DB[info.npcID] or nil
    if dbEntry and dbEntry.name ~= info.name then
        dbEntry = nil
    end
    local famInfo = self:GetPetFamilyInfo(info)
    local isBeast = (info.creatureType == '野兽') or (famInfo ~= nil)
    local parts = {}

    if info.alertKind == 'danger' then
        parts[#parts + 1] = '|cffff3333[高危巡逻! 注意规避]|r'
    elseif isBeast then
        local myLvl = UnitLevel('player') or 60
        local mobLvl = (info.level and info.level > 0) and info.level or (dbEntry and dbEntry.lvl or 0)
        if mobLvl > 0 and mobLvl > myLvl then
            parts[#parts + 1] = string.format('|cffff6644[差%d级可抓]|r', mobLvl - myLvl)
        else
            parts[#parts + 1] = '|cff00ff66[可驯服]|r'
        end
        if famInfo then
            parts[#parts + 1] = string.format('|cff88ddff%s|r·%s | 食谱:%s', famInfo.name, famInfo.skill, famInfo.diet)
        end
    end

    if dbEntry and dbEntry.note and info.alertKind ~= 'danger' then
        parts[#parts + 1] = '|cffffd100' .. dbEntry.note .. '|r'
    elseif dbEntry and dbEntry.note and #parts == 1 then
        parts[#parts + 1] = '|cffffaaaa' .. dbEntry.note .. '|r'
    end

    if #parts > 0 then
        return table.concat(parts, '  ')
    end
    return nil
end
