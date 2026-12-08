/^  - name: shop-keycloak$/,/^  # Valkey/{/^    digest: /d}
s/^  - name: shop-web$/  - \&w\n    name: shop-web/
s/^  - name: shop-keycloak$/  - <<: *w\n    name: shop-keycloak/
