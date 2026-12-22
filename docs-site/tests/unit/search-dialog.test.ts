/**
 * Tests for the search dialog over the exported index.
 *
 * The build is a static export, so the dialog has to search an index fetched from
 * `/api/search` rather than a server: `useStaticSearch` gets the active locale, and the
 * results the hook reports are what the list renders. A regression that drops the locale,
 * or that hands the list `undefined` instead of `null` when nothing was searched, is a
 * dialog that silently finds nothing on GitHub Pages. The fumadocs dialog parts are mocked
 * because the real ones are dialog primitives that want a DOM.
 */

import { createElement } from "react";
import { renderToStaticMarkup } from "react-dom/server";

import { beforeEach, describe, expect, it, vi } from "vitest";

import { SearchDialog } from "../../components/search-dialog";
import { SearchFromContext } from "../../components/search-from";
import { callsFor, docsSearchState, localeState, resetStubs, searchClientArgs } from "./helpers/fumadocs-stub";

vi.mock("fumadocs-ui/components/dialog/search", async () => {
  const { wrapperStub: stub } = await import("./helpers/fumadocs-stub");
  return {
    SearchDialog: stub("SearchDialogRoot"),
    SearchDialogClose: stub("SearchDialogClose"),
    SearchDialogContent: stub("SearchDialogContent"),
    SearchDialogHeader: stub("SearchDialogHeader"),
    SearchDialogIcon: stub("SearchDialogIcon"),
    SearchDialogInput: stub("SearchDialogInput"),
    SearchDialogList: stub("SearchDialogList"),
    SearchDialogOverlay: stub("SearchDialogOverlay")
  };
});

vi.mock("fumadocs-core/search/client/orama-static", async () => {
  const { useStaticSearchStub: hook } = await import("./helpers/fumadocs-stub");
  return { useStaticSearch: hook };
});

vi.mock("fumadocs-ui/contexts/i18n", async () => {
  const { useI18nStub: i18n } = await import("./helpers/fumadocs-stub");
  return { useI18n: i18n };
});

const results = [{ id: "1", url: "/operate", title: "Operate" }];

beforeEach(() => {
  resetStubs();
  docsSearchState.data = { query: "", items: results };
});

/** Props the layout's search provider hands the dialog. */
function dialogProps() {
  return { open: true, onOpenChange: vi.fn() };
}

/** Props the dialog received from the component under test. */
function rootProps(): Record<string, unknown> {
  const [call] = callsFor("SearchDialogRoot");
  if (!call) throw new Error("the dialog shell was never rendered");
  return call.props;
}

describe("SearchDialog", () => {
  it("renders the dialog parts around the results", () => {
    const html = renderToStaticMarkup(createElement(SearchDialog, dialogProps()));
    for (const part of [
      "SearchDialogRoot",
      "SearchDialogOverlay",
      "SearchDialogContent",
      "SearchDialogHeader",
      "SearchDialogList"
    ]) {
      expect(html).toContain(`data-stub="${part}"`);
    }
  });

  it("keeps the chrome in the order the stylesheet expects", () => {
    const html = renderToStaticMarkup(createElement(SearchDialog, dialogProps()));
    expect(html.indexOf('data-stub="SearchDialogIcon"')).toBeLessThan(
      html.indexOf('data-stub="SearchDialogInput"')
    );
    expect(html.indexOf('data-stub="SearchDialogInput"')).toBeLessThan(
      html.indexOf('data-stub="SearchDialogClose"')
    );
  });

  it("passes the rows the query returned to the list", () => {
    renderToStaticMarkup(createElement(SearchDialog, dialogProps()));
    const [list] = callsFor("SearchDialogList");
    expect(list?.props.items).toBe(results);
  });

  it("passes null rather than undefined when nothing was searched", () => {
    docsSearchState.data = undefined;
    renderToStaticMarkup(createElement(SearchDialog, dialogProps()));
    const [list] = callsFor("SearchDialogList");
    expect(list?.props.items).toBeNull();
  });

  it("forwards the query state to the dialog shell", () => {
    docsSearchState.search = "kasm";
    docsSearchState.isLoading = true;
    const props = dialogProps();
    renderToStaticMarkup(createElement(SearchDialog, props));
    expect(rootProps().search).toBe("kasm");
    expect(rootProps().isLoading).toBe(true);
    expect(rootProps().open).toBe(true);
    expect(rootProps().onOpenChange).toBe(props.onOpenChange);
  });

  it("routes the dialog's edits back through the hook", () => {
    renderToStaticMarkup(createElement(SearchDialog, dialogProps()));
    (rootProps().onSearchChange as (value: string) => void)("bazel");
    expect(docsSearchState.search).toBe("bazel");
  });

  it("passes the active locale and the exported index to the search hook", () => {
    renderToStaticMarkup(createElement(SearchDialog, dialogProps()));
    expect(searchClientArgs[0]).toEqual({ locale: "en", from: "/api/search" });
  });

  it("asks for the index under the base path the build was published at", () => {
    renderToStaticMarkup(
      createElement(
        SearchFromContext.Provider,
        { value: "/evo-t1-coder-stack/latest/api/search" },
        createElement(SearchDialog, dialogProps())
      )
    );
    expect(searchClientArgs[0]).toEqual({ locale: "en", from: "/evo-t1-coder-stack/latest/api/search" });
  });

  it("drops the locale from the hook options when the site has none", () => {
    localeState.locale = undefined;
    renderToStaticMarkup(createElement(SearchDialog, dialogProps()));
    expect(searchClientArgs[0]).toEqual({ from: "/api/search" });
  });
});
