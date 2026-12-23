<?php
/*
 * Enable the IPsec service on OPNsense 26.7 when the MVC UI reports it as
 * "disabled" (the new general.enabled field is a read-only legacy link).
 *
 * From the OPNsense console shell (option 8) or SSH:
 *   php /tmp/enable-ipsec.php
 *   configctl ipsec restart
 */
require_once("/usr/local/etc/inc/util.inc");
require_once("/usr/local/etc/inc/config.inc");

global $config;
if (!is_array($config['ipsec'])) {
    $config['ipsec'] = [];
}
$config['ipsec']['enable'] = '1';
write_config('SiteGateway: enable IPsec');
echo "ipsec.enable=1\n";
