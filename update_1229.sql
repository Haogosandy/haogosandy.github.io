-- 豪哥鮮遞 2026-12-29：新增澎湖醬料系列（常備菜，可在首頁與年菜頁加購）。可重複執行。
insert into catalog (name, spec, price, weigh, category, icon, description, active, sort, badge)
select v.name, '一罐', v.price, false, 'standing', 'jar', v.descr, true, v.sort, ''
from (values
  ('澎湖丁香醬', 250, '澎湖丁香魚，拌飯、拌麵、炒青菜', 20),
  ('澎湖小卷醬', 320, '澎湖小卷，拌飯、拌麵、炒青菜', 21),
  ('海鮮干貝醬', 280, '干貝加海鮮，拌飯、拌麵、炒青菜', 22),
  ('純干貝醬', 350, '整顆干貝，拌飯、拌麵、炒青菜', 23),
  ('吻仔魚醬', 300, '吻仔魚，拌飯、拌麵、炒青菜', 24)
) as v(name, price, descr, sort)
where not exists (select 1 from catalog c where c.name = v.name and c.category = 'standing');
