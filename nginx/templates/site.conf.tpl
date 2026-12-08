# Generado por waf-newsite: perfil={{PROFILE}} modo={{MODE}} ({{DATE}})
# Edita libremente; para cambiar de modo: waf-mode {{DOMAIN}} block|detect
server {
    listen 80;
    server_name {{DOMAIN}};

    set $waf_upstream {{UPSTREAM}};

    access_log /var/log/nginx/{{DOMAIN}}.access.log waf_main;

    include snippets/waf-engine.conf;
    include snippets/waf-mode-{{MODE}}.conf;
    include snippets/waf-common.conf;
{{PROFILE_INCLUDES}}
    limit_req zone=waf_general burst={{BURST}} nodelay;

    proxy_connect_timeout 10s;
{{LIMITS}}

    location / {
        include snippets/waf-proxy.conf;
        proxy_pass $waf_upstream;
    }
}
