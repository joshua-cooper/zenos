import Gcr from 'gi://Gcr?version=4';
import GLib from 'gi://GLib';
import GLibUnix from 'gi://GLibUnix';
import Notify from 'gi://Notify';
import System from 'system';

function notify(message) {
    Notify.init('OpenSSH');
    const notification = Notify.Notification.new(
        'SSH security key', GLib.markup_escape_text(message, -1), 'security-high-symbolic');
    notification.set_hint('transient', new GLib.Variant('b', true));

    // OpenSSH terminates the helper when the touch request ends.
    const loop = new GLib.MainLoop(null, false);
    GLibUnix.signal_add(GLib.PRIORITY_DEFAULT, 15, () => {
        notification.close();
        loop.quit();
        return GLib.SOURCE_REMOVE;
    });
    notification.connect('closed', () => loop.quit());
    notification.show();
    loop.run();
}

function ask(message, confirm) {
    const prompt = Gcr.SystemPrompt.open(-1, null);
    try {
        prompt.message = confirm ? 'Confirm SSH request' : 'SSH authentication';
        prompt.description = message;
        if (confirm)
            return prompt.confirm_run(null) === Gcr.PromptReply.CONTINUE;

        const password = prompt.password_run(null);
        if (password === null)
            return false;
        print(password);
        return true;
    } finally {
        prompt.close(null);
    }
}

const mode = GLib.getenv('SSH_ASKPASS_PROMPT');
const message = (ARGV[0] ?? 'OpenSSH').trim();
if (mode === 'none')
    notify(message);
else if (!ask(message, mode === 'confirm'))
    System.exit(1);
