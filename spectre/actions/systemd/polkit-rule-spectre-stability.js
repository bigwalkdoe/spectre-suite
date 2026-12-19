// Polkit rule: grant the spectre-stability-privileged helper ONLY to active
// members of the spectre system group. Everyone else is denied (action
// defaults are allow_* = no). This keeps manual pkexec use narrow while the
// root system timer invokes the helper directly (no polkit involved).
polkit.addRule(function(action, subject) {
    if (action.id === "org.spectre.stability.privileged" &&
        subject.isInGroup("spectre") &&
        subject.active) {
        return polkit.Result.YES;
    }
});
