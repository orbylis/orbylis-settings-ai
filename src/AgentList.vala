/*
 * SPDX-License-Identifier: GPL-2.0-or-later
 * SPDX-FileCopyrightText: 2026 Orbylis Desktop
 */

/** One agent as orbylis-agent lists it. */
public class AI.Agent : Object {
    public string id { get; construct; }
    public string name { get; construct; }
    public string state { get; construct; }
    public string local { get; construct; }
    public string? local_note { get; construct; }

    public Agent (string id, string name, string state, string local = "no", string? local_note = null) {
        Object (id: id, name: name, state: state, local: local, local_note: local_note);
    }

    public bool installed {
        get { return state != "not-installed"; }
    }
}

/** One model that can be chosen for an agent, as orbylis-agent --models lists it. */
public class AI.ModelOption : Object {
    public string id { get; construct; }
    public string label { get; construct; }
    public string group { get; construct; }

    public ModelOption (string id, string label, string group) {
        Object (id: id, label: label, group: group);
    }
}

/** What AI.AgentsSection decides about the agents, kept apart from the widgets. */
namespace AI.AgentList {
    /** The agents that can be the default one, in the order listed. */
    public Agent[] installed (Agent[] agents) {
        Agent[] found = {};
        foreach (var agent in agents) {
            if (agent.installed) {
                found += agent;
            }
        }

        return found;
    }

    /**
     * Which of the installed agents to show as the default: the saved one, otherwise the first, so that the list shows
     * what the shortcut will open. -1 when none is installed.
     */
    public int default_index (Agent[] installed, string saved) {
        for (var i = 0; i < installed.length; i++) {
            if (installed[i].id == saved) {
                return i;
            }
        }

        return installed.length > 0 ? 0 : -1;
    }

    /**
     * The choices in `orbylis-agent --models --json`, the agent's own first, and which one is chosen. Each option's group
     * is "", "cloud", "older" or "local". null when the output is not that.
     */
    public ModelOption[]? models (string output, out string chosen) {
        chosen = "";
        try {
            var parser = new Json.Parser ();
            parser.load_from_data (output);
            var root = parser.get_root ();
            if (root == null || root.get_node_type () != Json.NodeType.OBJECT || !root.get_object ().has_member ("models")) {
                return null;
            }

            chosen = root.get_object ().get_string_member ("choice");
            ModelOption[] found = { new ModelOption ("", _("Agent’s own choice"), "") };
            root.get_object ().get_array_member ("models").foreach_element ((array, i, node) => {
                var model = node.get_object ();
                var name = model.get_string_member ("name");
                if (model.get_boolean_member ("missing")) {
                    name = name == "" ? _("A model that is not installed") : _("%s (not available)").printf (name);
                } else if (model.get_boolean_member ("follows")) {
                    name = _("%s (newest)").printf (name);
                }

                found += new ModelOption (model.get_string_member ("id"), name, model.get_string_member ("group"));
            });
            return found;
        } catch (Error e) {
            return null;
        }
    }

    /** The heading over a group of models, "" for the one that needs none. */
    public string group_title (string group) {
        switch (group) {
            case "cloud": return _("Online");
            case "older": return _("Earlier Versions");
            case "local": return _("On This Computer");
            default: return "";
        }
    }

    /** The app IDs with one taken out. */
    public string[] without (string[] apps, string app_id) {
        string[] kept = {};
        foreach (var app in apps) {
            if (app != app_id) {
                kept += app;
            }
        }

        return kept;
    }

    /** Terminal's -e takes the whole command as one string; anything after it is read as Terminal's own options. */
    public string[] terminal_argv (string terminal, string program, string action, string id) {
        return { terminal, "-e", "%s %s --agent %s".printf (program, action, id) };
    }

    /**
     * Whether an agent a terminal was opened for has got where it was going. Installing goes on to signing in, in the
     * same terminal, so an agent that has only been installed is still being worked on.
     */
    public bool watch_done (string was, string now) {
        return now != was && !(was == "not-installed" && now == "not-signed-in");
    }
}
