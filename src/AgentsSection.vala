/*
 * SPDX-License-Identifier: GPL-2.0-or-later
 * SPDX-FileCopyrightText: 2026 Orbylis Desktop
 */

/**
 * The coding agent controls: which agent opens with the shortcut, whether a snapshot is taken before one runs without
 * asking, and whether agents are pointed at the models on this computer. These are the settings of orbylis-agent;
 * the section is left out when it is not installed.
 *
 * It also lists every agent orbylis-agent knows (it prints the list as JSON), says whether each is installed and
 * signed in, and installs or signs in on a terminal, where the person can see and answer what the agent asks.
 */
public class AI.AgentsSection : Gtk.Box {
    private const string SCHEMA = "org.orbylis.agent";
    private const string TASK_APPS = "task-apps";
    private const string MODELS = "models";

    public static bool available () {
        var source = SettingsSchemaSource.get_default ();
        return source != null && source.lookup (SCHEMA, true) != null;
    }

    private GLib.Settings settings;
    private Gtk.DropDown agent_dropdown;
    private Gtk.ListBox agent_rows;
    private AI.Agent[] agents = {};
    // The ones in the dropdown
    private AI.Agent[] installed = {};
    private bool updating = false;
    // The model row; null with an orbylis-agent that cannot list models
    private Gtk.DropDown? model_dropdown = null;
    private AI.ModelOption[] models = {};
    // Which look at the models is the newest, so that a slow one for another agent is dropped
    private uint models_asked = 0;
    // Looked at again for a while after a terminal was opened for an agent, until its state changes
    private uint watch_id = 0;

    // The grants name agents, whose names are only known once they have been asked for
    private delegate void Redraw ();
    private Redraw? redraw_apps = null;

    private static string program () {
        return Environment.get_variable ("ORBYLIS_AGENT_PROGRAM") ?? "orbylis-agent";
    }

    construct {
        orientation = VERTICAL;
        spacing = 12;

        settings = new GLib.Settings (SCHEMA);

        agent_dropdown = new Gtk.DropDown (new Gtk.StringList (null), null) {
            halign = END,
            valign = CENTER,
            hexpand = true
        };
        agent_dropdown.notify["selected"].connect (() => {
            if (updating || agent_dropdown.selected >= installed.length) return;
            settings.set_string ("default-agent", installed[agent_dropdown.selected].id);
        });

        append (row (
            _("Default agent"),
            _("Opens with %s.").printf ("<b>Super</b> + <b>Shift</b> + <b>A</b>"),
            agent_dropdown
        ));

        var has_models = settings.settings_schema.has_key (MODELS);
        if (has_models) {
            model_dropdown = new Gtk.DropDown (null, new Gtk.PropertyExpression (typeof (AI.ModelOption), null, "label")) {
                halign = END,
                valign = CENTER,
                hexpand = true,
                sensitive = false
            };
            model_dropdown.header_factory = model_headers ();
            model_dropdown.notify["selected"].connect (choose_model);
            append (row (
                _("Model"),
                _("What the default agent runs with. A model marked newest moves on to later versions by itself."),
                model_dropdown
            ));
            settings.changed["default-agent"].connect (() => refresh_models.begin ());
        }

        agent_rows = AI.Page.card_list ();
        agent_rows.visible = false;
        append (agent_rows);

        var snapshot_switch = new Gtk.Switch () {
            halign = END,
            valign = CENTER,
            hexpand = true
        };
        settings.bind ("snapshot-before-auto", snapshot_switch, "active", DEFAULT);
        append (row (
            _("Snapshot before an agent runs without asking"),
            _("Strata saves your home folder first, so the whole session can be undone. Without a snapshot, the agent does not run without asking."),
            snapshot_switch
        ));

        // An orbylis-agent that cannot list models has only this switch
        if (!has_models) {
            var local_switch = new Gtk.Switch () {
                halign = END,
                valign = CENTER,
                hexpand = true
            };
            settings.bind ("use-local-models", local_switch, "active", DEFAULT);
            append (row (
                _("Use the models on this computer"),
                _("Agents that can are set up to use them while they run, and nothing of their own is changed. The others keep using their own models."),
                local_switch
            ));
        }

        // An orbylis-agent from before the skills has no such key
        if (settings.settings_schema.has_key ("system-skills")) {
            var skills_switch = new Gtk.Switch () {
                halign = END,
                valign = CENTER,
                hexpand = true
            };
            settings.bind ("system-skills", skills_switch, "active", DEFAULT);
            settings.changed["system-skills"].connect (sync_skills);
            append (row (
                _("Teach agents about this computer"),
                _("Gives them instructions for Orbylis Desktop: changing settings, installing apps, finding out why something crashed and reporting it."),
                skills_switch
            ));
        }

        // An orbylis-agent without the task service has no such list
        if (settings.settings_schema.has_key (TASK_APPS)) {
            var apps_header = new Granite.HeaderLabel (_("Apps that can use agents without asking")) {
                secondary_text = _("You chose “Always Allow” for them. They can give an agent files to work on in the background.")
            };
            var app_rows = AI.Page.card_list ();
            append (apps_header);
            append (app_rows);
            redraw_apps = () => show_apps (apps_header, app_rows);
            settings.changed[TASK_APPS].connect (() => redraw_apps ());
            show_apps (apps_header, app_rows);
        }

        // Each time the page is shown: something may have been installed since
        map.connect (() => {
            refresh.begin ();
            refresh_models.begin ();
        });
    }

    private static Gtk.ListItemFactory model_headers () {
        var factory = new Gtk.SignalListItemFactory ();
        factory.setup.connect ((item) => {
            var label = new Gtk.Label (null) { halign = START, xalign = 0 };
            label.add_css_class ("small-label");
            label.add_css_class ("dim-label");
            ((Gtk.ListHeader) item).child = label;
        });
        factory.bind.connect ((item) => {
            var header = (Gtk.ListHeader) item;
            var label = (Gtk.Label) header.child;
            label.label = AI.AgentList.group_title (((AI.ModelOption) header.item).group);
            label.visible = label.label != "";
        });
        return factory;
    }

    /** Asks orbylis-agent what the default agent can run with. The first time can take a while. */
    private async void refresh_models () {
        if (model_dropdown == null) return;
        var asked = ++models_asked;
        var agent = settings.get_string ("default-agent");
        model_dropdown.sensitive = false;
        string? output = null;
        try {
            var launcher = new SubprocessLauncher (SubprocessFlags.STDOUT_PIPE | SubprocessFlags.STDERR_SILENCE);
            var child = launcher.spawnv ({ program (), "--models", "--json", "--agent", agent });
            yield child.communicate_utf8_async (null, null, out output, null);
        } catch (Error e) {
            warning ("Could not list the agent's models: %s", e.message);
        }

        if (asked != models_asked || output == null) return;
        string chosen;
        var found = AI.AgentList.models (output, out chosen);
        if (found == null) return;
        show_models (found, chosen);
    }

    private void show_models (AI.ModelOption[] found, string chosen) {
        updating = true;
        models = found;
        var groups = new GLib.ListStore (typeof (GLib.ListStore));
        GLib.ListStore? group = null;
        uint selected = 0;
        for (var i = 0; i < found.length; i++) {
            if (group == null || found[i].group != found[i - 1].group) {
                group = new GLib.ListStore (typeof (AI.ModelOption));
                groups.append (group);
            }

            group.append (found[i]);
            if (found[i].id == chosen) selected = i;
        }

        // A flattened list of lists, so the drop-down can head each group
        model_dropdown.model = new Gtk.FlattenListModel (groups);
        model_dropdown.selected = selected;
        model_dropdown.sensitive = true;
        updating = false;
    }

    private void choose_model () {
        if (updating || model_dropdown.selected >= models.length) return;
        var agent = settings.get_string ("default-agent");
        var saved = new VariantBuilder (new VariantType ("a{ss}"));
        var iter = settings.get_value (MODELS).iterator ();
        string id, model;
        while (iter.next ("{ss}", out id, out model)) {
            if (id != agent) saved.add ("{ss}", id, model);
        }

        saved.add ("{ss}", agent, models[model_dropdown.selected].id);
        settings.set_value (MODELS, saved.end ());
    }

    /** What was chosen with "Always Allow", each with a way to take it back. Left out when there is nothing. */
    private void show_apps (Gtk.Widget header, Gtk.ListBox rows) {
        var grants = settings.get_strv (TASK_APPS);
        header.visible = rows.visible = grants.length > 0;
        AI.Page.clear_list (rows);
        foreach (var grant in grants) rows.append (app_row (grant));
    }

    /* A grant is "app agent local|cloud", followed by a hash and the title where it is for one task that runs
     * programs. An app ID alone is from an earlier version, and no longer allows anything. */
    private Gtk.ListBoxRow app_row (string grant) {
        var parts = grant.split (" ", 5);
        var app_id = parts[0];
        var info = new DesktopAppInfo (app_id + ".desktop");
        var icon = info != null ? info.get_icon () : null;
        var box = new Gtk.Box (HORIZONTAL, 12);
        box.append (new Gtk.Image.from_gicon (icon ?? new ThemedIcon ("application-default-icon")) { pixel_size = 32 });

        var text = new Gtk.Box (VERTICAL, 0) { hexpand = true, valign = CENTER };
        // An app that has since been removed is named by its ID
        text.append (new Gtk.Label (info != null ? info.get_display_name () : app_id) { halign = START, xalign = 0 });
        if (parts.length >= 3) {
            var agent = parts[1];
            foreach (var known in agents) {
                if (known.id == parts[1]) agent = known.name;
            }
            var where = parts[2] == "local" ? _("on this computer") : _("in the cloud");
            var what = parts.length == 5 ? _("“%s”, which may run programs").printf (parts[4]) : _("Tasks that only read");
            var detail = new Gtk.Label ("%s · %s · %s".printf (what, agent, where)) {
                halign = START, xalign = 0, wrap = true
            };
            detail.add_css_class ("small-label");
            detail.add_css_class ("dim-label");
            text.append (detail);
        }
        box.append (text);

        var remove = new Gtk.Button.with_label (_("Remove")) { valign = CENTER };
        var held = grant;
        remove.clicked.connect (() => {
            settings.set_strv (TASK_APPS, AI.AgentList.without (settings.get_strv (TASK_APPS), held));
        });
        box.append (remove);
        return new Gtk.ListBoxRow () { child = box, activatable = false };
    }

    /** Puts the Orbylis skills in place for this account, or takes them away, after a setting that decides it changed. */
    public static void sync_skills () {
        try {
            new Subprocess.newv ({ program (), "--sync-skills" }, SubprocessFlags.STDERR_SILENCE);
        } catch (Error e) {
            warning ("Could not update the agent skills: %s", e.message);
        }
    }

    /** Asks orbylis-agent which agents there are and where each stands, then shows them. */
    private async void refresh () {
        try {
            var launcher = new SubprocessLauncher (SubprocessFlags.STDOUT_PIPE | SubprocessFlags.STDERR_SILENCE);
            var child = launcher.spawnv ({ program (), "--list", "--json" });
            string? output = null;
            yield child.communicate_utf8_async (null, null, out output, null);
            if (output == null) return;
            var parser = new Json.Parser ();
            parser.load_from_data (output);
            AI.Agent[] list = {};
            parser.get_root ().get_array ().foreach_element ((array, i, node) => {
                var o = node.get_object ();
                list += new AI.Agent (
                    o.get_string_member ("id"),
                    o.get_string_member ("name"),
                    o.get_string_member ("state"),
                    o.get_string_member ("local"),
                    o.has_member ("local_note") ? o.get_string_member ("local_note") : null
                );
            });
            agents = list;
            show_agents ();
            if (redraw_apps != null) redraw_apps ();
        } catch (Error e) {
            warning ("Could not list the coding agents: %s", e.message);
        }
    }

    private void show_agents () {
        updating = true;
        installed = AI.AgentList.installed (agents);
        var names = new Gtk.StringList (null);
        foreach (var agent in installed) names.append (agent.name);
        var saved = settings.get_string ("default-agent");
        var selected = AI.AgentList.default_index (installed, saved);
        if (selected < 0) {
            names.append (_("No agents installed"));
        } else if (installed[selected].id != saved) {
            settings.set_string ("default-agent", installed[selected].id);
        }

        agent_dropdown.model = names;
        agent_dropdown.selected = int.max (selected, 0);
        agent_dropdown.sensitive = selected >= 0;
        updating = false;

        AI.Page.clear_list (agent_rows);
        foreach (var agent in agents) agent_rows.append (agent_row (agent));
        agent_rows.visible = agents.length > 0;
    }

    private static string state_text (string state) {
        switch (state) {
            case "signed-in": return _("Ready");
            case "not-signed-in": return _("Installed, not signed in");
            case "not-installed": return _("Not installed");
            default: return _("Installed");
        }
    }

    private static string local_text (AI.Agent e) {
        switch (e.local) {
            case "yes": return _("Can use the models on this computer");
            case "untested": return _("Can use the models on this computer (not tested)");
            default: return e.local_note ?? _("Uses its own models only");
        }
    }

    private Gtk.ListBoxRow agent_row (AI.Agent entry) {
        // Two plain labels in a box centred on the icon: Granite's header label leaves room above its text, which put the
        // icon higher than the words
        var title = new Gtk.Label ("<b>%s</b>".printf (Markup.escape_text (entry.name))) { halign = START, xalign = 0, use_markup = true };
        var detail = new Gtk.Label ("%s · %s".printf (state_text (entry.state), local_text (entry))) {
            halign = START, xalign = 0, wrap = true
        };
        detail.add_css_class ("small-label");
        detail.add_css_class ("dim-label");
        var header = new Gtk.Box (VERTICAL, 1) { hexpand = true, valign = CENTER };
        header.append (title);
        header.append (detail);
        var box = new Gtk.Box (HORIZONTAL, 12);
        // The icon theme has orbylis-agent-<id> for each agent in the catalog; an agent added later without one shows a generic icon
        box.append (new Gtk.Image.from_icon_name ("orbylis-agent-" + entry.id) { pixel_size = 32, valign = CENTER });
        box.append (header);

        // Both open a terminal: an install can take a while, and signing in asks the person things only they can answer
        if (entry.state == "not-installed") {
            var install = new Gtk.Button.with_label (_("Install")) { valign = CENTER };
            install.add_css_class ("suggested-action");
            install.clicked.connect (() => open_terminal (entry, "--install"));
            box.append (install);
        } else if (entry.state == "not-signed-in") {
            var sign_in = new Gtk.Button.with_label (_("Sign In")) { valign = CENTER };
            sign_in.add_css_class ("suggested-action");
            sign_in.clicked.connect (() => open_terminal (entry, "--login"));
            box.append (sign_in);
        }
        return new Gtk.ListBoxRow () { child = box, activatable = false };
    }

    private void open_terminal (AI.Agent entry, string action) {
        try {
            var terminal = Environment.get_variable ("ORBYLIS_AGENT_TERMINAL") ?? "org.orbylis.terminal";
            new Subprocess.newv (AI.AgentList.terminal_argv (terminal, program (), action, entry.id), SubprocessFlags.NONE);
        } catch (Error e) {
            warning ("Could not open a terminal: %s", e.message);
            return;
        }
        watch (entry.id, entry.state);
    }

    // The terminal runs on its own, so look again until this agent has got further, for a few minutes at most
    private void watch (string id, string was) {
        if (watch_id != 0) Source.remove (watch_id);
        var polls = 0;
        watch_id = Timeout.add_seconds (4, () => {
            polls++;
            refresh.begin ((o, r) => {
                refresh.end (r);
                foreach (var e in agents) {
                    if (e.id == id && AI.AgentList.watch_done (was, e.state)) polls = 1000;
                }
            });
            if (polls >= 45 || polls >= 1000) {
                watch_id = 0;
                return Source.REMOVE;
            }
            return Source.CONTINUE;
        });
    }

    ~AgentsSection () {
        if (watch_id != 0) Source.remove (watch_id);
    }

    private static Gtk.Widget row (string title, string subtitle, Gtk.Widget control) {
        var header = new Granite.HeaderLabel (title) {
            mnemonic_widget = control,
            secondary_text = subtitle
        };
        var grid = new Gtk.Grid () {
            column_spacing = 12
        };
        grid.attach (header, 0, 0);
        grid.attach (control, 1, 0);
        return grid;
    }
}
