/*
 * SPDX-License-Identifier: GPL-2.0-or-later
 * SPDX-FileCopyrightText: 2026 Orbylis Desktop
 */

/**
 * The assistant's settings: which model answers it, and its shortcut. What its tools may do is on the Tools page, and
 * whether it may use models elsewhere is under Cloud Providers, as for every app.
 */
public class AI.OrbyPage : Switchboard.SettingsPage {
    private const string APP_ID = "org.orbylis.orby";

    private Gtk.DropDown model = new Gtk.DropDown (null, null) { valign = CENTER };
    private string[] ids = {};
    private bool loading = false;

    public OrbyPage () {
        Object (
            title: _("Orby"),
            icon: new ThemedIcon (APP_ID),
            description: _("The assistant that answers questions and works your computer for you.")
        );
    }

    public static bool installed () {
        return new DesktopAppInfo (APP_ID + ".desktop") != null;
    }

    construct {
        var list = AI.Page.card_list ();
        list.valign = START;
        add_answerer (list);

        add_voice (list);

        add_folders (list);

        var shortcut = new Gtk.LinkButton.with_label ("settings://input/keyboard/shortcuts", _("Keyboard Settings…")) { valign = CENTER };
        list.append (row (_("Shortcut"), _("Super+Space opens Orby and holding Super+Alt+V talks to it, unless you changed them."), shortcut));

        var source = SettingsSchemaSource.get_default ();
        if (source != null && source.lookup (APP_ID, true) != null) {
            var share = new Gtk.Switch () { valign = CENTER };
            new GLib.Settings (APP_ID).bind ("share-personal-data", share, "active", DEFAULT);
            list.append (row (_("Share with cloud models"), _("Let a cloud model use your files, mail, calendar, tasks, reminders and what your apps show. Private windows and encrypted mail are never sent."), share));
        }

        var open = new Gtk.Button.with_label (_("Open Orby")) { valign = CENTER };
        open.clicked.connect (() => {
            try {
                new DesktopAppInfo (APP_ID + ".desktop").launch (null, open.get_display ().get_app_launch_context ());
            } catch (Error e) {
                warning (e.message);
            }
        });
        list.append (row (_("Try it"), _("What Orby may do is set under Tools, once it has been opened."), open));
        child = list;

        model.notify["selected"].connect (() => {
            if (loading || model.selected >= ids.length) return;
            var request = new Json.Object ();
            request.set_string_member ("model", ids[model.selected]);
            var node = new Json.Node (Json.NodeType.OBJECT);
            node.set_object (request);
            string reply;
            AI.CloudSection.request ("/orbylis/v1/prefs?app=" + APP_ID, Json.to_string (node, false), out reply);
        });
        map.connect (reload);
    }

    /* What answers: a model, or a coding agent, which is run by orbylis-agent with no tools but Orby's */
    private Gtk.ListBoxRow model_row;
    private Gtk.ListBoxRow? agent_row = null;
    private Gtk.ListBoxRow? agent_model_row = null;
    private Gtk.DropDown answerer = new Gtk.DropDown.from_strings ({ _("A model"), _("A coding agent") }) { valign = CENTER };
    private Gtk.DropDown agent = new Gtk.DropDown (null, null) { valign = CENTER };
    private Gtk.DropDown agent_model = new Gtk.DropDown (null, null) { valign = CENTER };
    private string[] agent_ids = {};
    private string[] agent_model_ids = {};
    private bool filling = false;
    private uint listings = 0;

    private static string agent_program () {
        return Environment.get_variable ("ORBYLIS_AGENT_PROGRAM") ?? "orbylis-agent";
    }

    private void add_answerer (Gtk.ListBox list) {
        model_row = row (_("Model"), _("Automatic picks the most capable model on this computer that can use tools."), model);
        var source = SettingsSchemaSource.get_default ();
        var schema = source != null ? source.lookup (APP_ID, true) : null;
        if (schema == null || !schema.has_key ("backend") || Environment.find_program_in_path (agent_program ()) == null) {
            list.append (model_row);
            return;
        }
        var chosen = new GLib.Settings (APP_ID);
        list.append (row (_("Answers with"), _("A coding agent uses Orby’s tools and none of its own. What you ask goes to the company that makes it, unless it runs a model on this computer."), answerer));
        list.append (model_row);
        agent_row = row (_("Coding agent"), _("Claude Code and Codex can be used, once installed and signed in."), agent);
        list.append (agent_row);
        agent_model_row = row (_("Agent’s model"), _("Which model the agent uses when it answers Orby."), agent_model);
        list.append (agent_model_row);

        answerer.selected = chosen.get_string ("backend") == "agent" ? 1 : 0;
        show_answerer ();
        answerer.notify["selected"].connect (() => {
            chosen.set_string ("backend", answerer.selected == 1 ? "agent" : "model");
            show_answerer ();
            list_agents.begin (chosen);
        });
        agent.notify["selected"].connect (() => {
            if (filling || agent.selected >= agent_ids.length) return;
            // A model belongs to its agent
            chosen.set_string ("agent-model", "");
            chosen.set_string ("agent", agent_ids[agent.selected]);
            list_models.begin (chosen);
        });
        agent_model.notify["selected"].connect (() => {
            if (filling || agent_model.selected >= agent_model_ids.length) return;
            chosen.set_string ("agent-model", agent_model_ids[agent_model.selected]);
        });
        map.connect (() => list_agents.begin (chosen));
    }

    private void show_answerer () {
        var by_agent = answerer.selected == 1;
        model_row.visible = !by_agent;
        agent_row.visible = agent_model_row.visible = by_agent;
    }

    private static async string? agent_says (string[] arguments) {
        string[] argv = { agent_program () };
        foreach (var a in arguments) argv += a;
        try {
            var process = new Subprocess.newv (argv, SubprocessFlags.STDOUT_PIPE | SubprocessFlags.STDERR_SILENCE);
            string? output;
            yield process.communicate_utf8_async (null, null, out output, null);
            return output;
        } catch (Error e) {
            warning ("Could not ask orbylis-agent: %s", e.message);
            return null;
        }
    }

    private async void list_agents (GLib.Settings chosen) {
        if (answerer.selected != 1) return;
        var output = yield agent_says ({ "--list", "--json" });
        if (output == null) return;
        string[] ids = { "" };
        string[] names = { _("The default agent") };
        try {
            var parser = new Json.Parser ();
            parser.load_from_data (output);
            foreach (var node in parser.get_root ().get_array ().get_elements ()) {
                var o = node.get_object ();
                if (!o.get_boolean_member_with_default ("chat", false)) continue;
                if (o.get_string_member ("state") == "not-installed") continue;
                ids += o.get_string_member ("id");
                names += o.get_string_member ("name");
            }
        } catch (Error e) {
            warning ("Could not read the agents: %s", e.message);
        }
        filling = true;
        agent_ids = ids;
        agent.model = new Gtk.StringList (names);
        for (var i = 0; i < ids.length; i++) {
            if (chosen.get_string ("agent") == ids[i]) agent.selected = i;
        }
        filling = false;
        yield list_models (chosen);
    }

    // The default agent's id: the agents' own setting, where there is one
    private static string agent_id (GLib.Settings chosen) {
        var id = chosen.get_string ("agent");
        if (id != "") return id;
        var source = SettingsSchemaSource.get_default ();
        return source != null && source.lookup ("org.orbylis.agent", true) != null
            ? new GLib.Settings ("org.orbylis.agent").get_string ("default-agent") : "claude";
    }

    private async void list_models (GLib.Settings chosen) {
        var mine = ++listings;
        agent_model.sensitive = false;
        var output = yield agent_says ({ "--models", "--json", "--agent", agent_id (chosen) });
        if (mine != listings) return;
        string current;
        var found = output != null ? AI.AgentList.models (output, out current) : null;
        filling = true;
        string[] ids = {};
        string[] names = {};
        if (found != null) {
            foreach (var option in found) {
                ids += option.id;
                var group = AI.AgentList.group_title (option.group);
                names += group == "" ? option.label : "%s · %s".printf (option.label, group);
            }
        } else {
            ids = { "" };
            names = { _("Agent’s own choice") };
        }
        agent_model_ids = ids;
        agent_model.model = new Gtk.StringList (names);
        for (var i = 0; i < ids.length; i++) {
            if (chosen.get_string ("agent-model") == ids[i]) agent_model.selected = i;
        }
        agent_model.sensitive = true;
        filling = false;
    }

    /* Voice: the simple choices are Orby's own keys; setting up, samples and listening go through Orby itself */
    private const string VOICE_PATH = "/org/orbylis/orby/Voice";
    private const string VOICE_INTERFACE = "org.orbylis.orby.Voice1";

    private Gtk.Button setup = new Gtk.Button.with_label (_("Set Up")) { valign = CENTER };
    private Gtk.Label setup_state = new Gtk.Label ("") { halign = START, xalign = 0, wrap = true };
    private Gtk.Switch hotword = new Gtk.Switch () { valign = CENTER, sensitive = false };
    private Gtk.DropDown voice = new Gtk.DropDown (null, null) { valign = CENTER };
    private string[] voice_ids = {};
    private bool showing = false;
    private uint signal_id = 0;
    private GLib.Settings? orby = null;

    private void add_voice (Gtk.ListBox list) {
        var source = SettingsSchemaSource.get_default ();
        var schema = source != null ? source.lookup (APP_ID, true) : null;
        if (schema == null || !schema.has_key ("hotword")) return;
        orby = new GLib.Settings (APP_ID);

        var text = new Gtk.Box (VERTICAL, 2) { hexpand = true, valign = CENTER };
        text.append (new Gtk.Label (_("Voice")) { halign = START, xalign = 0 });
        setup_state.add_css_class (Granite.CssClass.DIM);
        text.append (setup_state);
        var box = new Gtk.Box (HORIZONTAL, 12);
        box.append (text);
        box.append (setup);
        list.append (new Gtk.ListBoxRow () { child = box, activatable = false });
        setup.clicked.connect (() => call.begin ("SetUp", null));

        list.append (row (_("Listen for “Hey Orby”"),
                          _("The microphone is listened to on this computer, and nothing is kept. It stops while the screen is locked or the microphone is muted."),
                          hotword));
        hotword.notify["active"].connect (() => {
            if (!showing) call.begin ("SetHotword", new Variant ("(b)", hotword.active));
        });

        var play = new Gtk.Button.from_icon_name ("media-playback-start-symbolic") {
            tooltip_text = _("Hear this voice"), valign = CENTER
        };
        play.clicked.connect (() => {
            if (voice.selected < voice_ids.length) call.begin ("Sample", new Variant ("(s)", voice_ids[voice.selected]));
        });
        var voices = new Gtk.Box (HORIZONTAL, 6);
        voices.append (voice);
        voices.append (play);
        list.append (row (_("Orby’s voice"), _("The system voice is the plain one the computer reads with."), voices));
        voice.notify["selected"].connect (() => {
            if (!showing && voice.selected < voice_ids.length) orby.set_string ("voice", voice_ids[voice.selected]);
        });

        string[] when = { "voice", "always", "never" };
        var speak = new Gtk.DropDown.from_strings ({ _("After I speak"), _("Always"), _("Never") }) { valign = CENTER };
        for (var i = 0; i < when.length; i++) {
            if (orby.get_string ("speak") == when[i]) speak.selected = i;
        }
        speak.notify["selected"].connect (() => orby.set_string ("speak", when[speak.selected]));
        list.append (row (_("Speak answers"), _("Pressing Super+Alt+V or saying “Hey Orby” stops Orby speaking."), speak));

        var speed = new Gtk.Scale.with_range (HORIZONTAL, 0.5, 2.0, 0.1) { width_request = 180, valign = CENTER };
        speed.add_mark (1.0, BOTTOM, null);
        orby.bind ("speed", speed.adjustment, "value", DEFAULT);
        list.append (row (_("Speaking speed"), _("How fast Orby talks."), speed));
        var volume = new Gtk.Scale.with_range (HORIZONTAL, 0.1, 1.5, 0.1) { width_request = 180, valign = CENTER };
        volume.add_mark (1.0, BOTTOM, null);
        orby.bind ("volume", volume.adjustment, "value", DEFAULT);
        list.append (row (_("Voice volume"), _("Compared with everything else the computer plays."), volume));

        map.connect (() => show_voice.begin ());
    }

    private async void call (string method, Variant? arguments) {
        try {
            var bus = yield Bus.get (BusType.SESSION);
            yield bus.call (APP_ID, VOICE_PATH, VOICE_INTERFACE, method, arguments, null, DBusCallFlags.NONE, 30000);
        } catch (Error e) {
            DBusError.strip_remote_error (e);
            setup_state.label = e.message;
        }
        yield show_voice ();
    }

    private async void show_voice () {
        try {
            var bus = yield Bus.get (BusType.SESSION);
            if (signal_id == 0) {
                signal_id = bus.signal_subscribe (APP_ID, VOICE_INTERFACE, "Changed", VOICE_PATH, null, DBusSignalFlags.NONE,
                                                  () => show_voice.begin ());
            }
            var reply = yield bus.call (APP_ID, VOICE_PATH, VOICE_INTERFACE, "Status", null, new VariantType ("(s)"),
                                        DBusCallFlags.NONE, 30000);
            unowned string json;
            reply.get ("(&s)", out json);
            var status = Json.from_string (json).get_object ();
            var installed = status.get_boolean_member ("installed");
            var dictation = status.get_boolean_member ("dictation");
            var progress = status.get_double_member ("progress");
            var error = status.get_string_member ("error");
            showing = true;
            string[] ids = { "system" };
            string[] names = { _("System voice") };
            foreach (var node in status.get_array_member ("voices").get_elements ()) {
                ids += node.get_object ().get_string_member ("id");
                names += node.get_object ().get_string_member ("name");
            }
            voice_ids = ids;
            voice.model = new Gtk.StringList (names);
            for (var i = 0; i < ids.length; i++) {
                if (orby.get_string ("voice") == ids[i]) voice.selected = i;
            }
            hotword.active = orby.get_boolean ("hotword");
            hotword.sensitive = installed && dictation;
            showing = false;
            setup.visible = !(installed && dictation);
            setup.sensitive = progress < 0;
            if (progress >= 0) setup_state.label = _("Downloading the speech models: %d%%").printf ((int) (progress * 100));
            else if (error != "") setup_state.label = error;
            else if (installed && dictation) setup_state.label = _("Ready. Speech is recognised and spoken on this computer.");
            else setup_state.label = _("Downloads about %s of speech models, and turns dictation on.").printf (
                format_size (status.get_int_member ("download_bytes")));
        } catch (Error e) {
            setup_state.label = _("Orby did not answer.");
            debug ("%s", e.message);
        }
    }

    /* The folders Orby may find and read files in; unset stands for the usual ones */
    private void add_folders (Gtk.ListBox list) {
        var source = SettingsSchemaSource.get_default ();
        var schema = source != null ? source.lookup (APP_ID, true) : null;
        if (schema == null || !schema.has_key ("folders")) return;
        var settings = new GLib.Settings (APP_ID);

        var add = new Gtk.Button.with_label (_("Add Folder…")) { valign = CENTER };
        var header = row (_("Folders Orby may look in"),
                          _("Orby can find, read and open files in these, and nowhere else. It finds only what your computer indexes for search."), add);
        list.append (header);
        var folders = new Gtk.Box (VERTICAL, 2) { margin_start = 12 };
        list.append (new Gtk.ListBoxRow () { child = folders, activatable = false });

        SourceFunc show = () => {
            Gtk.Widget? old;
            while ((old = folders.get_first_child ()) != null) folders.remove (old);
            var chosen = chosen_folders (settings);
            foreach (var folder in chosen) {
                var path = folder;
                var home = Environment.get_home_dir ();
                var label = new Gtk.Label (path.has_prefix (home + "/") ? path.substring (home.length + 1) : path) {
                    halign = START, hexpand = true, ellipsize = Pango.EllipsizeMode.MIDDLE
                };
                var drop = new Gtk.Button.from_icon_name ("list-remove-symbolic") { tooltip_text = _("Do not look here") };
                drop.add_css_class ("flat");
                drop.clicked.connect (() => {
                    string[] left = {};
                    foreach (var other in chosen_folders (settings)) {
                        if (other != path) left += other;
                    }
                    settings.set_value ("folders", new Variant.maybe (null, new Variant.strv (left)));
                });
                var line = new Gtk.Box (HORIZONTAL, 6);
                line.append (label);
                line.append (drop);
                folders.append (line);
            }
            if (chosen.length == 0) folders.append (new Gtk.Label (_("None: Orby has no access to your files.")) { halign = START });
            return Source.REMOVE;
        };
        settings.changed["folders"].connect (() => show ());
        show ();

        add.clicked.connect (() => {
            var dialog = new Gtk.FileDialog () { title = _("Choose a Folder for Orby"), modal = true };
            dialog.select_folder.begin (add.get_root () as Gtk.Window, null, (o, result) => {
                try {
                    var path = dialog.select_folder.end (result).get_path ();
                    if (path == null || path == "/") return;
                    var chosen = chosen_folders (settings);
                    if (!(path in chosen)) chosen += path;
                    settings.set_value ("folders", new Variant.maybe (null, new Variant.strv (chosen)));
                } catch (Error e) {
                    debug ("%s", e.message);
                }
            });
        });
    }

    // The same as Orby takes it
    private static string[] chosen_folders (GLib.Settings settings) {
        var value = settings.get_value ("folders").get_maybe ();
        if (value != null) return value.dup_strv ();
        string[] result = {};
        UserDirectory[] usual = {
            UserDirectory.DOCUMENTS, UserDirectory.DOWNLOAD, UserDirectory.MUSIC, UserDirectory.PICTURES, UserDirectory.VIDEOS
        };
        foreach (var kind in usual) {
            unowned var folder = Environment.get_user_special_dir (kind);
            if (folder != null && folder != Environment.get_home_dir () && FileUtils.test (folder, FileTest.IS_DIR)) result += folder;
        }
        return result;
    }

    private static Gtk.ListBoxRow row (string title, string detail, Gtk.Widget control) {
        var name = new Gtk.Label (title) { halign = START, xalign = 0 };
        var about = new Gtk.Label (detail) { halign = START, xalign = 0, wrap = true };
        about.add_css_class (Granite.CssClass.DIM);
        var text = new Gtk.Box (VERTICAL, 2) { hexpand = true, valign = CENTER };
        text.append (name);
        text.append (about);
        var box = new Gtk.Box (HORIZONTAL, 12);
        box.append (text);
        box.append (control);
        return new Gtk.ListBoxRow () { child = box, activatable = false };
    }

    private void reload () {
        loading = true;
        string[] new_ids = { "" };
        string[] names = { _("Automatic") };
        var chosen = "";
        string reply;
        try {
            if (AI.CloudSection.request ("/orbylis/v1/models", null, out reply) == 200) {
                foreach (var node in Json.from_string (reply).get_object ().get_array_member ("models").get_elements ()) {
                    var m = node.get_object ();
                    var kind = m.get_string_member ("kind");
                    if (kind != "chat" && kind != "coding") continue;
                    var where = m.get_string_member_with_default ("where", "local");
                    var id = m.get_string_member ("id");
                    var name = m.get_string_member ("name");
                    // The same names Orby stores: a paired computer's model carries the computer
                    if (where.has_prefix ("paired:")) {
                        id = where + "/" + id;
                        name = _("%s, on %s").printf (name, where.substring (7));
                    } else if (where.has_prefix ("cloud:")) {
                        name = _("%s (cloud)").printf (name);
                    }
                    new_ids += id;
                    names += name;
                }
            }
            if (AI.CloudSection.request ("/orbylis/v1/prefs?app=" + APP_ID, null, out reply) == 200) {
                chosen = Json.from_string (reply).get_object ().get_string_member_with_default ("model", "");
            }
        } catch (Error e) {
            warning ("Orby's model: %s", e.message);
        }
        ids = new_ids;
        model.model = new Gtk.StringList (names);
        uint selected = 0;
        for (var i = 0; i < ids.length; i++) {
            if (ids[i] == chosen) selected = i;
        }
        model.selected = selected;
        loading = false;
    }
}
