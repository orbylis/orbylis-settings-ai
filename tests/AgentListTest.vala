/*
 * SPDX-License-Identifier: GPL-2.0-or-later
 * SPDX-FileCopyrightText: 2026 Orbylis Desktop
 */

AI.Agent[] sample () {
    return {
        new AI.Agent ("claude", "Claude Code", "not-installed"),
        new AI.Agent ("codex", "Codex", "not-signed-in"),
        new AI.Agent ("agy", "Antigravity", "not-installed"),
        new AI.Agent ("gemini", "Gemini CLI", "signed-in"),
        new AI.Agent ("goose", "Goose", "unknown")
    };
}

string ids (AI.Agent[] agents) {
    string[] found = {};
    foreach (var agent in agents) {
        found += agent.id;
    }

    return string.joinv (" ", found);
}

void test_installed_only () {
    assert_cmpstr (ids (AI.AgentList.installed (sample ())), CompareOperator.EQ, "codex gemini goose");
}

void test_default_kept () {
    var installed = AI.AgentList.installed (sample ());
    assert_cmpint (AI.AgentList.default_index (installed, "gemini"), CompareOperator.EQ, 1);
}

void test_default_falls_back () {
    var installed = AI.AgentList.installed (sample ());
    assert_cmpint (AI.AgentList.default_index (installed, "claude"), CompareOperator.EQ, 0);
}

void test_default_none_installed () {
    var none = AI.AgentList.installed ({ new AI.Agent ("claude", "Claude Code", "not-installed") });
    assert_cmpint (none.length, CompareOperator.EQ, 0);
    assert_cmpint (AI.AgentList.default_index (none, "claude"), CompareOperator.EQ, -1);
}

void test_terminal_argv () {
    foreach (var action in new string[] { "--install", "--login" }) {
        var argv = AI.AgentList.terminal_argv ("term", "orbylis-agent", action, "agy");
        assert_cmpint (argv.length, CompareOperator.EQ, 3);
        assert_cmpstr (argv[0], CompareOperator.EQ, "term");
        assert_cmpstr (argv[1], CompareOperator.EQ, "-e");
        assert_cmpstr (argv[2], CompareOperator.EQ, "orbylis-agent %s --agent agy".printf (action));
    }
}

void test_watch () {
    assert_false (AI.AgentList.watch_done ("not-installed", "not-installed"));
    assert_false (AI.AgentList.watch_done ("not-installed", "not-signed-in"));
    assert_true (AI.AgentList.watch_done ("not-installed", "signed-in"));
    assert_true (AI.AgentList.watch_done ("not-installed", "unknown"));
    assert_false (AI.AgentList.watch_done ("not-signed-in", "not-signed-in"));
    assert_true (AI.AgentList.watch_done ("not-signed-in", "signed-in"));
}

void test_without () {
    assert_cmpstrv (AI.AgentList.without ({ "a.b", "c.d", "e.f" }, "c.d"), { "a.b", "e.f" });
    assert_cmpuint (AI.AgentList.without ({ "a.b" }, "a.b").length, CompareOperator.EQ, 0);
}

void test_models () {
    string chosen;
    var found = AI.AgentList.models ("""{"agent":"claude","choice":"cloud:opus","models":[
        {"id":"cloud:opus","name":"Opus 9","group":"cloud","follows":true,"missing":false},
        {"id":"cloud:old","name":"Opus 8","group":"older","follows":false,"missing":false},
        {"id":"local:gone","name":"gone","group":"local","follows":false,"missing":true}]}""", out chosen);
    assert_cmpstr (chosen, CompareOperator.EQ, "cloud:opus");
    assert_cmpint (found.length, CompareOperator.EQ, 4);
    assert_cmpstr (found[0].id, CompareOperator.EQ, "");
    assert_cmpstr (found[1].label, CompareOperator.EQ, "Opus 9 (newest)");
    assert_cmpstr (found[2].label, CompareOperator.EQ, "Opus 8");
    assert_cmpstr (found[3].label, CompareOperator.EQ, "gone (not available)");
    assert_cmpstr (AI.AgentList.group_title (found[0].group), CompareOperator.EQ, "");
    assert_cmpstr (AI.AgentList.group_title (found[3].group), CompareOperator.EQ, "On This Computer");
    // An orbylis-agent that does not know --models says something else
    assert_null (AI.AgentList.models ("Unknown option --models", out chosen));
}

int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/agents/installed-only", test_installed_only);
    Test.add_func ("/agents/default/kept", test_default_kept);
    Test.add_func ("/agents/default/falls-back", test_default_falls_back);
    Test.add_func ("/agents/default/none-installed", test_default_none_installed);
    Test.add_func ("/agents/terminal-argv", test_terminal_argv);
    Test.add_func ("/agents/watch", test_watch);
    Test.add_func ("/agents/without", test_without);
    Test.add_func ("/agents/models", test_models);
    return Test.run ();
}
