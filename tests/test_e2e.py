"""第二層：網頁實際操作測試（像真的客人一樣點網頁）

用 Playwright 開一個看不見的 Chrome，打開本機的網站檔案，
並且把 config.js 換成空的 → 網站進入「預覽模式」，不會連到正式資料庫，
所以怎麼點、怎麼送單都不會產生真的訂單。
"""
import functools, http.server, re, socketserver, threading
from pathlib import Path
import pytest
from playwright.sync_api import sync_playwright, expect

ROOT = Path(__file__).resolve().parent.parent


class _Quiet(http.server.SimpleHTTPRequestHandler):
    def log_message(self, *a):
        pass


@pytest.fixture(scope="session")
def base_url():
    srv = socketserver.ThreadingTCPServer(("127.0.0.1", 0), functools.partial(_Quiet, directory=str(ROOT)))
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    yield f"http://127.0.0.1:{srv.server_address[1]}"
    srv.shutdown()


@pytest.fixture(scope="session")
def browser():
    with sync_playwright() as p:
        b = p.chromium.launch()
        yield b
        b.close()


@pytest.fixture
def page(browser, base_url, request):
    mobile = getattr(request, "param", None) == "mobile"
    ctx = browser.new_context(viewport={"width": 390, "height": 844} if mobile else {"width": 1280, "height": 900})
    pg = ctx.new_page()
    pg.errors = []
    pg.on("pageerror", lambda e: pg.errors.append(str(e)))

    def route(r):
        url = r.request.url
        if url.split("?")[0].endswith("/config.js"):
            return r.fulfill(body="window.HAOGE_CONFIG = {};", content_type="application/javascript")
        if url.startswith(base_url):
            return r.continue_()
        return r.abort()          # 擋掉所有外部連線：保證測試絕對碰不到正式資料庫

    pg.route("**/*", route)
    pg.base = base_url
    yield pg
    ctx.close()


def open_page(pg, name):
    pg.goto(f"{pg.base}/{name}")
    pg.wait_for_load_state("networkidle")
    return pg


def price_of(pg, name):
    card = pg.locator(".card", has=pg.get_by_role("button", name=f"增加 {name}")).first
    return int(re.sub(r"[^0-9]", "", card.locator(".price").first.inner_text()))


def add(pg, name, times=1):
    for _ in range(times):
        pg.get_by_role("button", name=f"增加 {name}").first.click()


def cart_total(pg):
    return int(re.sub(r"[^0-9]", "", pg.locator("#cartTxt b").inner_text()))


def fill_ny(pg, name="測試客", phone="0912345678", agree=True, delivery=False, addr="", group=False):
    pg.fill("#fName", name)
    pg.fill("#fPhone", phone)
    pg.check(f"input[name=m][value={'delivery' if delivery else 'pickup'}]")
    if delivery:
        pg.fill("#fAddr", addr)
        pg.set_checked("#fGrp", group)
    pg.set_checked("#fAgree", agree)
    pg.click("#fBtn")
    pg.wait_for_timeout(150)
    if pg.locator(".receipt").count():      # 送出成功，表單已換成收據
        return ""
    return pg.locator("#fErr").inner_text()


# ---------------- 三個頁面都能正常打開 ----------------
@pytest.mark.parametrize("name", ["index.html", "newyear.html", "admin.html"])
def test_page_loads_without_js_errors(page, name):
    open_page(page, name)
    assert page.errors == [], f"{name} 有程式錯誤：{page.errors}"


# ---------------- 年菜頁 ----------------
def test_ny_has_key_sections(page):
    open_page(page, "newyear.html")
    expect(page.locator("#grid .card").first).to_be_visible()
    expect(page.get_by_role("button", name="增加 漿漿組")).to_have_count(1)
    body = page.locator("body").inner_text()
    for must in ["蔡小姐", "haogosandyph@gmail.com", "解除權", "3,000", "5,000"]:
        assert must in body, f"年菜頁找不到「{must}」"


def test_ny_cart_add_remove_and_total(page):
    open_page(page, "newyear.html")
    p = price_of(page, "花雕醉蝦")
    add(page, "花雕醉蝦", 2)
    expect(page.locator("#cart")).to_have_class(re.compile("show"))
    assert cart_total(page) == p * 2
    page.get_by_role("button", name="減少 花雕醉蝦").first.click()
    assert cart_total(page) == p
    expect(page.locator("#sumBox")).to_contain_text("花雕醉蝦")


def test_ny_cart_survives_reload(page):
    open_page(page, "newyear.html")
    add(page, "花雕醉蝦")
    page.reload(); page.wait_for_load_state("networkidle")
    assert cart_total(page) == price_of(page, "花雕醉蝦")


def test_ny_checkout_validation_messages(page):
    open_page(page, "newyear.html")
    add(page, "花雕醉蝦")
    assert "姓名" in fill_ny(page, name="")
    assert "手機" in fill_ny(page, phone="123")
    assert "同意" in fill_ny(page, agree=False)
    assert "地址" in fill_ny(page, delivery=True, addr="短")


def test_ny_delivery_minimums(page):
    open_page(page, "newyear.html")
    p = price_of(page, "筍香封元蹄")
    n = -(-3000 // p)                       # 剛好過 3,000 需要幾份
    add(page, "筍香封元蹄", n - 1)          # 差一份 → 未滿 3,000
    assert "宅配需滿額" in fill_ny(page, delivery=True, addr="新竹縣竹北市某某路 100 號")
    add(page, "筍香封元蹄")                 # 滿 3,000、但勾團體 → 要 5,000
    if p * n < 5000:
        assert "宅配需滿額" in fill_ny(page, delivery=True, addr="新竹縣竹北市某某路 100 號", group=True)
    assert fill_ny(page, delivery=True, addr="新竹縣竹北市某某路 100 號") == ""
    expect(page.locator(".receipt")).to_contain_text("年菜訂單已送出")


def test_ny_standing_only_needs_a_ny_dish(page):
    open_page(page, "newyear.html")
    add(page, "漿漿組")
    assert "至少選一道年菜" in fill_ny(page)


def test_ny_successful_order_shows_receipt(page):
    open_page(page, "newyear.html")
    add(page, "花雕醉蝦"); p1 = cart_total(page)
    add(page, "漿漿組"); p2 = cart_total(page) - p1
    assert p2 == 300, f"漿漿組應該是 $300，實際 ${p2}"
    assert fill_ny(page) == ""
    r = page.locator(".receipt")
    expect(r).to_contain_text("訂單編號")
    assert str(f"{p1 + p2:,}") in r.inner_text()
    expect(page.locator("#cart")).not_to_have_class(re.compile("show"))   # 購物車清空


def test_ny_double_click_submits_once(page):
    open_page(page, "newyear.html")
    add(page, "花雕醉蝦")
    page.fill("#fName", "測試客"); page.fill("#fPhone", "0912345678"); page.check("#fAgree")
    page.locator("#fBtn").dblclick()
    expect(page.locator(".receipt")).to_have_count(1)


@pytest.mark.parametrize("page", ["mobile"], indirect=True)
def test_ny_mobile_no_sideways_scroll(page):
    open_page(page, "newyear.html")
    add(page, "花雕醉蝦")
    w = page.evaluate("[document.documentElement.scrollWidth, window.innerWidth]")
    assert w[0] <= w[1] + 1, f"手機版會左右滑動：頁面寬 {w[0]}、螢幕寬 {w[1]}"


# ---------------- 首頁每週訂購 ----------------
def test_home_weekly_catch_order_flow(page):
    """首頁「本週現場漁獲」：選品 → 填姓名＋手機末三碼 → 送出"""
    open_page(page, "index.html")
    add(page, "白鬚蝦仁")
    expect(page.locator("#cart")).to_have_class(re.compile("show"))
    page.click("#cartGo")
    page.click("#fBtn")
    assert "姓名" in page.locator("#fErr").inner_text()
    page.fill("#fName", "測試客"); page.fill("#fTail", "12"); page.click("#fBtn")
    assert "手機" in page.locator("#fErr").inner_text()
    page.fill("#fTail", "123"); page.click("#fBtn")
    expect(page.locator("#chkBox .receipt")).to_contain_text("訂單已送出")


def test_home_standing_order_flow(page):
    """首頁「常備菜單」是另一個獨立的購物車和表單"""
    open_page(page, "index.html")
    add(page, "花枝丸")
    expect(page.locator("#stChk")).to_be_visible()
    page.click("#sBtn")
    assert "姓名" in page.locator("#sErr").inner_text()
    page.fill("#sName", "測試客"); page.fill("#sPhone", "123"); page.click("#sBtn")
    assert "手機" in page.locator("#sErr").inner_text()
    page.fill("#sPhone", "0912345678"); page.click("#sBtn")
    assert "同意" in page.locator("#sErr").inner_text()
    page.check("#sAgree"); page.click("#sBtn")
    expect(page.locator("#stChk .receipt")).to_be_visible()


def test_home_has_legal_notice(page):
    open_page(page, "index.html")
    body = page.locator("body").inner_text()
    for must in ["蔡小姐", "haogosandyph@gmail.com"]:
        assert must in body, f"首頁找不到「{must}」"


# ---------------- 連結與圖片 ----------------
@pytest.mark.parametrize("name", ["index.html", "newyear.html"])
def test_local_links_and_images_exist(page, name):
    open_page(page, name)
    page.evaluate("window.scrollTo(0, document.body.scrollHeight)")
    refs = page.evaluate("""[...document.querySelectorAll('a[href], img[src]')].map(e => e.getAttribute('href') || e.getAttribute('src'))""")
    missing = []
    for r in set(refs):
        if not r or re.match(r"^(https?:|mailto:|tel:|#|data:|blob:|javascript:)", r):
            continue
        path = (ROOT / r.split("?")[0].split("#")[0].lstrip("/"))
        if not path.exists():
            missing.append(r)
    assert not missing, f"{name} 有找不到的檔案：{missing}"


def test_images_actually_load(page):
    open_page(page, "newyear.html")
    page.evaluate("window.scrollTo(0, document.body.scrollHeight)"); page.wait_for_timeout(800)
    broken = page.evaluate("""[...document.images].filter(i => i.complete && i.getAttribute('src') && !/^https?:/.test(i.getAttribute('src')) && i.naturalWidth === 0).map(i => i.getAttribute('src'))""")
    assert not broken, f"破圖：{broken}"
