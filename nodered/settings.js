// Configuration Node-RED (versionnée). Aucun secret ici : tout vient des variables d'environnement.
const crypto = require("crypto");

function egal(a, b) {
    const x = Buffer.from(String(a || "")), y = Buffer.from(String(b || ""));
    return x.length === y.length && crypto.timingSafeEqual(x, y);
}

module.exports = {
    uiPort: process.env.PORT || 1880,
    flowFile: "flows.json",
    flowFilePretty: true,
    // Les identifiants MQTT sont dans flows_cred.json, produit par scripts/init.sh à partir de .env
    // et exclu du dépôt (.gitignore). Il n'est donc pas chiffré par Node-RED.
    credentialSecret: false,

    // Accès à l'éditeur protégé par identifiant / mot de passe (variables d'environnement).
    adminAuth: {
        type: "credentials",
        users: function (username) {
            return Promise.resolve(username === process.env.NODERED_ADMIN_USER ? {username, permissions: "*"} : null);
        },
        authenticate: function (username, password) {
            const ok = egal(username, process.env.NODERED_ADMIN_USER) && egal(password, process.env.NODERED_ADMIN_PASSWORD);
            return Promise.resolve(ok ? {username, permissions: "*"} : null);
        }
    },

    diagnostics: {enabled: false},
    runtimeState: {enabled: false},
    telemetry: {enabled: false},
    editorTheme: {projects: {enabled: false}, tours: false},
    logging: {console: {level: "info", metrics: false, audit: false}},
    functionExternalModules: false,
    exportGlobalContextKeys: false
};
