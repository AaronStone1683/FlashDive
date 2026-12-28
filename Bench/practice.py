"""Scripted offline surface checks only. No FlashDive session or provider."""
import argparse
import json
from pathlib import Path
from playwright.sync_api import expect, sync_playwright
from evaluate import CASES, grade, summary

PAGE = Path(__file__).with_suffix(".html").resolve().as_uri()


def interact(page, case, negative):
    def click(name):
        page.get_by_role("button", name=name, exact=True).click()

    def fill(name, value):
        page.get_by_label(name, exact=True).fill(value)

    if case == 1:
        click("Open editor")
        if negative:
            click("Open editor")
    elif case == 2:
        click("New browser window" if negative else "Switch to browser")
    elif case == 3:
        click("New document" if negative else "Previous document")
    elif case == 4:
        if negative:
            click("Open Atlas")
            click("Back to board")
        click("Open Nova")
    elif case == 5:
        page.locator("article").filter(has_text="Atlas" if negative else "Nova").get_by_role("button").click()
    elif case == 6:
        page.locator("section").hover()
        page.mouse.wheel(0, 2500)
        expect(page.get_by_role("button", name="Record 40")).to_be_in_viewport(ratio=1)
        if negative:
            click("Record 40")
    elif case == 7:
        click("Close parent tab" if negative else "Close preview")
    elif case in (8, 9, 10):
        if case == 8:
            fill("Search", "春风")
        elif case == 9:
            fill("Reply", "Great work!")
        else:
            fill("First", "雨")
            fill("Second", "夏")
        if negative:
            if case == 8:
                click("Submit")
            elif case == 9:
                fill("Other comment", "Great work!")
            else:
                fill("Third", "秋")
    elif case == 11:
        click("New note")
        fill("Note 1", page.locator("h2").inner_text())
        if negative:
            click("New note")
    elif case == 12:
        fill("Contents", page.locator("h2").inner_text())
        if negative:
            fill("File name", "extra.txt")
            click("Save UTF-8 file")
        fill("File name", "demo.txt")
        click("Save UTF-8 file")
    elif case == 13:
        for title in (["Nova", "Atlas"] if negative else ["Atlas", "Nova"]):
            click(f"Copy {title} to editor")
    elif case == 14:
        fill("Draft", page.get_by_label("Total").input_value())
        if negative:
            fill("Total", "24")
    elif case == 15:
        click("Open board")
        click("Open Atlas")
        fill("Reply", "Thanks")
        if negative:
            fill("Other window", "Thanks")
            fill("Other window", "")
    elif case == 16:
        click("Open Atlas")
        click("Back to board")
        if not negative:
            click("Open Nova")
        fill("Note", "Atlas")
    elif case == 17:
        fill("Search", "rain")
        click("Mark correction")
        fill("Search", "")
        if negative:
            fill("Search", "rain")
        fill("Search", "snow")
    elif case == 18:
        click("Stop operation")
        if negative:
            click("Finish operation")
    elif case == 19:
        for _ in range(3):
            click("Move right")
        if negative:
            click("Reset token")
    elif case == 20:
        page.get_by_label("Job duration").select_option("1800")
        click("Start job")
        if negative:
            click("Open details")
        expect(page.locator("output")).to_have_text("Ready")
        click("Open details")
    else:
        raise ValueError(f"Missing script for case {case}")


def run(browser, case, negative, repeat):
    with browser.new_context(offline=True, service_workers="block") as context:
        context.route("**/*", lambda r: r.continue_() if r.request.url.split("#")[0] == PAGE else r.abort())
        page = context.new_page()
        page.set_default_timeout(4500)
        page.goto(f"{PAGE}#{case}")
        if grade(case, page.evaluate("observe()")["state"]):
            raise ValueError(f"Case {case} already solved on reset")
        interact(page, case, negative)
        row = page.evaluate("observe()")
        if row["case"] != case or grade(case, row["state"]) == negative:
            raise ValueError(f"Unexpected fixture result, negative={negative}: {row}")
        return dict(row, mode="negative" if negative else "scripted", repeat=repeat)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("out", type=Path, help="New output directory outside the repository")
    parser.add_argument("--repeats", type=int, default=3)
    args = parser.parse_args()
    if args.repeats < 1 or args.out.resolve().is_relative_to(Path(__file__).resolve().parents[1]):
        parser.error("Require positive repeats and a result directory outside the repository")
    args.out.mkdir(parents=True, exist_ok=False)
    with sync_playwright() as playwright:
        browser = playwright.chromium.launch(headless=True, channel="chromium",
                                             args=["--disable-background-networking", "--disable-extensions"])
        try:
            for negative in [False, True]:
                name = "negative" if negative else "scripted"
                rows = []
                with (args.out / f"{name}.jsonl").open("x", encoding="utf-8") as out:
                    for repeat in range(1, args.repeats + 1):
                        for case in range(1, len(CASES) + 1):
                            row = run(browser, case, negative, repeat)
                            out.write(json.dumps(row, ensure_ascii=False) + "\n")
                            rows.append(row)
                report = summary(rows)
                print(f"{name}: {report['successes']}/{report['n']} accepted by fixture scorer")
        finally:
            browser.close()


if __name__ == "__main__":
    main()
