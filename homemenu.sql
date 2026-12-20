-- 豪哥鮮遞 家常菜單（常備品）同步：以《澎湖家常菜單》為準。可以重複執行。
-- 名稱要和網站上的家常菜單一致，網站用名稱對應照片和料理提案。
-- 花枝漿系列拆成三種口味，方便備料。
with m(name, spec, price, icon, description, sort) as (values
  ('花枝丸',       '500g・約 14–15 粒', 300, 'ball',    '整塊花枝打漿，彈牙多汁', 1),
  ('花枝排',       '10 片',             300, 'cuttle',  '外皮酥脆、內裡彈牙', 2),
  ('花枝春捲',     '6 條／盒',          170, 'cuttle',  '氣炸、油炸都酥脆', 3),
  ('花枝油條',     '3 條／包',          250, 'cuttle',  '外酥內彈的海產店經典', 4),
  ('花枝蝦餅',     '2 片裝',            250, 'cake',    '煎到金黃最好吃', 5),
  ('花枝蝦漿',     '每條',              110, 'cuttle',  '花枝漿系列：包水餃、煎餅、煮湯', 6),
  ('花枝漿',       '每條',              110, 'cuttle',  '花枝漿系列：包水餃、煎餅、煮湯', 7),
  ('飛魚卵墨魚漿', '每條',              110, 'roe',     '花枝漿系列：顏色特別、口感彈脆', 8),
  ('澎湖手工魚粿', '約 6–7 條／包',     100, 'fish',    '關東煮、氣炸、熱炒都適合', 9),
  ('手工黑輪',     '1 包',              100, 'fish',    '煮湯、快炒、烘蛋都好用', 10),
  ('狗母魚丸',     '1 包',              100, 'ball',    '澎湖古早味魚丸', 11),
  ('飛魚卵香腸',   '5 條／盒',          220, 'roe',     '咬下去有爆卵口感', 12),
  ('墨魚香腸',     '5 條／盒',          220, 'roe',     '墨魚汁入腸，切面黑白分明', 13)
), upd as (
  update catalog c set spec = m.spec, price = m.price, icon = m.icon, description = m.description,
         sort = m.sort, active = true, weigh = false
  from m where c.category = 'standing' and c.name = m.name
  returning c.name
)
insert into catalog (name, spec, price, weigh, category, icon, description, sort, active)
select m.name, m.spec, m.price, false, 'standing', m.icon, m.description, m.sort, true
from m where not exists (select 1 from catalog c where c.category = 'standing' and c.name = m.name);

-- 不在家常菜單上的舊範本品項先下架（資料保留，後台「菜單庫」可以再打開）
update catalog set active = false
where category = 'standing'
  and name not in ('花枝丸','花枝排','花枝春捲','花枝油條','花枝蝦餅','花枝蝦漿','花枝漿','飛魚卵墨魚漿',
                   '澎湖手工魚粿','手工黑輪','狗母魚丸','飛魚卵香腸','墨魚香腸');
