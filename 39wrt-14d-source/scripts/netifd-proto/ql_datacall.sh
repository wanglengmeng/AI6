#!/bin/sh
# Copyright :
# Copyright (c) 2023, Quectel Wireless Solutions Co., Ltd. All rights reserved.
# Quectel Wireless Solutions Proprietary and Confidential.

[ -n "$INCLUDE_ONLY" ] || {
. /lib/functions.sh
. /lib/functions/network.sh
. ../netifd-proto.sh
. /usr/share/libubox/jshn.sh
init_proto "$@"
}

. /lib/netifd/ql-sim-recovery.sh

# The vendor CLI uses AT for SIM mapping/APN lookup. Choose the native
# transport up front, independently of an optional or busy WebUI AT service.
ql_datacall() { WRT39_NATIVE_AT=1 /usr/bin/ql_datacall "$@"; }

proto_ql_datacall_init_config() {
    available=1
    no_device=1
    teardown_on_l3_link_down=1

    proto_config_add_string apn
    proto_config_add_string pincode
    proto_config_add_int auth
    proto_config_add_int mtu
    proto_config_add_string username
    proto_config_add_string password
    proto_config_add_string bearer_bitmask
    proto_config_add_string iabearer_bitmask
    proto_config_add_int roamingtype
    proto_config_add_int iptype
    proto_config_add_string staticip
    proto_config_add_string staticgw
    proto_config_add_string staticmask
    proto_config_add_string staticdns
    proto_config_add_string staticipv6
    proto_config_add_string staticgwv6
    proto_config_add_string staticipv6prefix
    proto_config_add_string staticdnsv6
    proto_config_add_string iaapn
    proto_config_add_int iaiptype
    proto_config_add_int iaroamingtype
    proto_config_add_int rattype
    proto_config_add_string plmn
    proto_config_add_int mode
    proto_config_add_int auto_conf
    proto_config_add_int retry
    proto_config_add_int ql_conf
    proto_config_add_int ql_monitor
    proto_config_add_int dataroaming
    proto_config_add_string gid1
    proto_config_add_int defaultroute
    proto_config_add_defaults
}

check_auto_apn_prov() {
    local old_plmn="$1" old_gid="$2" iface="$3"
    local apn_data selected_ip
    cellular_ready "$iface" || return 1
    apn_data=$(ql_datacall --apn_provision_by_sim)
    [ -n "$apn_data" ] && json_load "$apn_data" || return 0
    local db_apn
    json_get_var db_apn apn
    local db_auth
    json_get_var db_auth auth_type
    local db_username
    json_get_var db_username user
    local db_password
    json_get_var db_password password
    local db_roamingtype
    json_get_var db_roamingtype roaming_protocol
    local db_iaroamingtype
    json_get_var db_iaroamingtype iaroaming_protocol
    local db_iptype
    json_get_var db_iptype protocol
    local db_iaapn
    json_get_var db_iaapn iaapn
    local db_iaiptype
    json_get_var db_iaiptype iaprotocol
    local db_plmn
    json_get_var db_plmn plmn
    local db_mtu
    json_get_var db_mtu mtu
    local db_gid1
    json_get_var db_gid1 mvno_match_data
    case "$db_plmn" in ''|*[!0-9]*) return 0;; esac
    [ "${#db_plmn}" -eq 5 ] || [ "${#db_plmn}" -eq 6 ] || return 0
    [ "$db_plmn" = "$old_plmn" ] && [ "$db_gid1" = "$old_gid" ] && return 0
    selected_ip=$(uci -q get "network.$iface.cellular_iptype")
    [ -n "$selected_ip" ] || selected_ip=$(uci -q get "network.$iface.x300max_iptype")
    case "$selected_ip" in 1|2|3) db_iptype="$selected_ip";; esac
    # Recheck admission after the potentially slow SIM/APN query.
    cellular_ready "$iface" || return 1
    uci set "network.$iface.apn=$db_apn"
    uci set "network.$iface.auth=$db_auth"
    uci set "network.$iface.username=$db_username"
    uci set "network.$iface.password=$db_password"
    uci set "network.$iface.roamingtype=$db_roamingtype"
    uci set "network.$iface.iaroamingtype=$db_iaroamingtype"
    uci set "network.$iface.iptype=$db_iptype"
    uci set "network.$iface.iaapn=$db_iaapn"
    uci set "network.$iface.iaiptype=$db_iaiptype"
    uci set "network.$iface.plmn=$db_plmn"
    uci set "network.$iface.mtu=$db_mtu"
    uci set "network.$iface.gid1=$db_gid1"
    uci commit network
    # Reload changed configuration without forcing a manually stopped interface up.
    ubus call network reload >/dev/null
    proto_notify_error "$iface" APN_CHANGE
    exit 1
}

#ql_data_monitor interface ifname
#monitor data transmission
ql_data_monitor() {
    local interface="$1"
    local ifname="$2"
    local mode="$3"
    local vlan_id="$4"
    local cnt=0
    local failure=0
    local ports
    local len
    local array_start_rx_packets=""
    local array_end_rx_packets=""

    start_tx_packets=$(cat /sys/class/net/"$ifname"/statistics/tx_packets)
    start_rx_packets=$(cat /sys/class/net/"$ifname"/statistics/rx_packets)

    if [ "$mode" -eq 2 ]; then
        if [ "$vlan_id" -eq 0 ]; then
            ports="$(uci -q get network.@device[0].ports | sed 's/ ccmni[0-9]*//')"
        else
            ports="$(uci -q get network.ql_lan$vlan_id.ports | sed 's/ ccmni[0-9]*//')"
        fi
        set -- $ports
        len=$#
        for member in $ports
        do
            array_start_rx_packets="$array_start_rx_packets $(cat /sys/class/net/"$member"/statistics/rx_packets)"
        done
    fi

    while true;
    do
        if [ $cnt -eq 60 ] ; then
            end_tx_packets=$(cat /sys/class/net/"$ifname"/statistics/tx_packets)
            end_rx_packets=$(cat /sys/class/net/"$ifname"/statistics/rx_packets)

            during_tx_packets=$(($end_tx_packets-$start_tx_packets))
            during_rx_packets=$(($end_rx_packets-$start_rx_packets))

            echo "$ifname during_tx_packets:$during_tx_packets  during_rx_packets:$during_rx_packets"

            if [ "$mode" -eq 2 ]; then
                array_end_rx_packets=""
                for member in $ports
                do
                    array_end_rx_packets="$array_end_rx_packets $(cat /sys/class/net/"$member"/statistics/rx_packets)"
                done

                for i in `seq 1 1 $len`
                do
                    set -- $array_start_rx_packets
                    eval "start_rx=\$$i"
                    set -- $array_end_rx_packets
                    eval "end_rx=\$$i"
                    member_during_rx_packets=$(($end_rx-$start_rx))
                    set -- $ports
                    eval "member=\$$i"
                    echo "$member during_rx_packets:$member_during_rx_packets"
                    [ "$member_during_rx_packets" -gt 10 ] && break
                done

                if [ $during_tx_packets -gt 10 ] && [ $during_rx_packets -eq 0 ] && [ "$member_during_rx_packets" -gt 10 ]; then
                    failure=1
                else
                    failure=0
                fi
            else
                if [ $during_tx_packets -gt 10 ] && [ $during_rx_packets -eq 0 ]; then
                    failure=1
                else
                    failure=0
                fi
            fi

            if [ $failure -eq 1 ] ; then
                cellular_ready "$interface" || return 1
                ubus call "network.interface.$interface" notify_proto '{"action":7}'
                return
            else
                uci set network."$interface".pdp_reset=0
                uci set network."$interface".reattach=0
                uci commit network
                cnt=0
                start_tx_packets=$end_tx_packets
                start_rx_packets=$end_rx_packets
                if [ "$mode" -eq 2 ]; then
                    array_start_rx_packets=$array_end_rx_packets
                fi
            fi
        fi

        sleep 1
        let cnt++
    done
}

# Device-side user data/RF policy must also apply to netifd retries.
wrt39_cellular_allowed() {
    cellular_policy "$1"
}

# Apply Helper's explicit roaming preference without committing other UCI edits.
wrt39_cellular_roaming() {
    local preference
    if [ -x /usr/bin/wrt39-helper ]; then
        preference="$(/usr/bin/wrt39-helper cellular-roaming)"
        case "$preference" in 0|1) dataroaming="$preference" ;; esac
    fi
}

# This is a reference design by Mediatek
proto_ql_datacall_setup() {
    local interface="$1"
    wrt39_cellular_allowed "$interface" || return 1
    local sim_state timeout retry imei vlan

    sensitive_log=`uci get system.@system[0].enable_sensitive_log`

    echo "proto_ql_datacall_setup with $interface"

    # Meta mode handling
    bootmode=$(hexdump -v /proc/device-tree/chosen/atag,boot | awk '{print $6}')
    echo  "bootmode:${bootmode}" > /tmp/boot.txt
    if [ "$bootmode" = "0001" ] ;
    then
        proto_notify_error "$interface" META_MODE
        proto_block_restart "$interface"
        return 1
    fi

    # Modem exception handling with retry for 12 * 30 seconds
    modem_try=12
    while [ "$modem_try" -gt 0 ]
    do
        modem_status=$(cat /sys/kernel/ccci/boot | cut -c 5)
        if [ "$modem_status" = 5 ] ; then
            let modem_try--
            if [ "$modem_try" -eq 0 ] ; then
                proto_notify_error "$interface" MODEM_EXCEPTION
                cellular_retry_later "$interface"
                return 1
            fi
            sleep 30
            echo "Modem exception retry: $modem_try times to left"
        else
            break
        fi
    done

    # Check srv ready
    srv_retry=120
    while [ "$srv_retry" -gt 0 ]
    do
        netd_srv=$(ubus call service list | grep ql_netd)
        if [ -z "$netd_srv" ] ; then
           echo "Wait for ql_netd service ready"
        fi

        ril_srv=$(ubus call service list | grep ql_ril_service)
        if [ -z "$ril_srv" ] ; then
           echo "Wait for ql_ril_service service ready"
        fi

        atcid=$(ubus call service list | grep atcid)
        if [ -z "$atcid" ] ; then
           echo "Wait for atcid ready"
        fi

        submonitor=$(ubus call service list | grep submonitor)
        if [ -z "$submonitor" ] ; then
           echo "Wait for submonitor ready"
        fi

        if [ -n "$netd_srv" ] && [ -n "$ril_srv" ] && [ -n "$atcid" ] ; then
            break;
        fi

        let srv_retry--
        if [ "$srv_retry" -eq 0 ] ; then
            proto_notify_error "$interface" SERVICE_IS_NOT_READY
            cellular_retry_later "$interface"
            return 1
        else
            sleep 1
        fi
    done


    # Read from /etc/config/network
    json_get_vars apn auth mtu username password roamingtype iptype staticip staticgw staticmask staticdns staticipv6 staticgwv6 staticipv6prefix staticdnsv6 iaapn iaiptype iaroamingtype rattype plmn mode auto_conf retry bearer_bitmask iabearer_bitmask dataroaming ql_conf ql_monitor gid1 defaultroute
    callid=$(echo "$interface" | sed 's/[^0-9]//g')
    [ -z "$callid" ] && callid="1"
    [ -z "$timeout" ] && timeout="5"
    [ -z "$retry" ] && retry="2"
    vlan=$(uci -q get network."$interface".vlan)
    [ -z "$vlan" ] && vlan="0"
    # The IP type is IPv4v6
    [ -z "$roamingtype" ] && roamingtype="3"
    [ -z "$iaroamingtype" ] && iaroamingtype=${roamingtype}
    [ -z "$iptype" ] && iptype="3"
    # NR + LTE + UMTS
    [ -z "$rattype" ] && rattype="0"
    # Mode: 1 => Routing 2 => Bridge
    [ -z "$mode" ] && mode="1"
    [ -z "$mtu" ] && mtu="0"
    [ -z "$auto_conf" ] && auto_conf="1"
    [ -z "$plmn" ] && plmn=""
    [ -z "$gid1" ] && gid1=""
    [ -z "$iaapn" ] && iaapn=${apn}
    [ "$iaapn" -eq 0 ] && iaapn=""
    [ -z "$iaiptype" ] && iaiptype=${iptype}
    [ -z "$auth" ] && auth="0"
    [ -z "$bearer_bitmask" ] && bearer_bitmask="0xfffdffff"
    [ -z "$iabearer_bitmask" ] && iabearer_bitmask=${bearer_bitmask}
    [ -z "$dataroaming" ] && dataroaming="0"
    [ -z "$defaultroute" ] && defaultroute="1"

    [ -z "$ql_conf" ] && ql_conf="0"
    [ -z "$ql_monitor" ] && ql_monitor="0"

    # Multiple PDNs
    if [ $callid -gt 1 ] ; then
        auto_conf="0"
    fi

    # A cold boot or a newly inserted SIM must be ready before APN discovery.
    cellular_ready "$interface" || return 1

    # Check APN provision from SIM
    if [ "$auto_conf" = "1" ] ; then
        check_auto_apn_prov "$plmn" "$gid1" "$interface" || return 1
    fi

    # UI configuration issue, no APN
    if [ -z "$apn" ] ; then
        echo "APN is empty"
    fi

    if [ ${mode} -eq 2 ] || [ ${mode} -eq 3 ] ; then
        echo "Bridge mode is enabled"
        sysctl -w net.ipv6.conf.default.accept_ra=0
        echo 1 > /proc/ccmni/bridge_mode_control
    fi

    # Check CFUN State
    cfun_retry=5
    while [ "$cfun_retry" -gt 0 ]
    do
        cfun_state=$(ql_datacall --nw_radio_state_get)

        if [ "$cfun_state" != "2" ] ; then
            echo "radio state get failed or state is off"
            let cfun_retry--
            if [ "$cfun_retry" -eq 0 ] ; then
                proto_notify_error "$interface" RADIO_OFF
                wrt39_cellular_allowed "$interface" || return 1
                cellular_retry_later "$interface"
                return 1
            fi
            sleep 3
        else
            break
        fi
    done

    # Only allow the first WAN to set ia apn
    if [ "$callid" -eq 1 ] ; then
        echo "Radio on ia:[${iaapn} ${iaiptype} ${iaroamingtype} ${dataroaming}]"
        wrt39_cellular_roaming
        ql_datacall --check_ia "${iaapn}" ${iaiptype} ${iaroamingtype} "${username}" "${password}" ${auth} ${iabearer_bitmask} ${dataroaming}
    fi

    # Identity is informational: the modem can be registered while this
    # query returns an empty result. Data activation does not use this cache.
    # Keep valid read-only results, but never permanently block WAN on it.
    imei=$(ql_datacall --get_imei)
    case "$imei" in
        ''|*[!0-9]*) imei= ;;
    esac
    if [ "${#imei}" -eq 15 ]; then
        printf '%s\n' "$imei" > /tmp/imei
    else
        logger -t ql_datacall "Identity query unavailable; continuing native data activation"
    fi

    net_srv=$(ubus call service list | grep mtk_netagent)
    if [ -z "$net_srv" ] ; then
       echo "Wait for mtk_netagnet service ready"
       sleep 1
       return 1
    fi



    # Wait network registartion status
    echo "Check Network status"
    nw_status=$(ql_datacall --check_nw_status)
    echo -n "modem camp on" > /proc/bootprof

    # Avoid duplicate dialing with the ID
    ql_datacall --data_call_deact "$callid"


    echo "starting connection with apn '${apn}' in '${nw_status}' mtu:${mtu}"
    json_init
    json_add_int "call_id" "$callid"
    json_add_string "apn" "$apn"
    json_add_int    "ip_type" "$iptype"
    json_add_int    "roaming_type" "$roamingtype"
    json_add_int    "auth_type" "$auth"
    json_add_string "username" "$username"
    json_add_string "password" "$password"
    json_add_string "bearer_bitmask" "$bearer_bitmask"
    json_add_int "mtu" "$mtu"
    json_add_int "mode" "$mode"

    cmd_args=`json_dump`

    while [ "$retry" -gt 0 ]
    do
        cellular_ready "$interface" || return 1
        data_call_result=`(ql_datacall --data_call_act "${cmd_args}")`
        result=
        json_load "$data_call_result" && json_get_var result result
        echo "data call result:${result}"
        if [ "$result" = "0" ] ; then
            echo "Connect OK"
            break;
        elif [ "$result" = "-2" ] ; then
            ql_datacall --data_call_deact "$callid"
            sleep 3
            retry=$((retry - 1))
            if [ "$retry" -eq 0 ]; then
                proto_notify_error "$interface" CONNECT_FAILED_RETRY_LATER
                cellular_retry_later "$interface"
                return 1
            fi
        else
            sleep 3
            if [ "$callid" -eq 1 ] ; then
                wrt39_cellular_roaming
                ql_datacall --check_ia "${iaapn}" ${iaiptype} ${iaroamingtype} "${username}" "${password}" ${auth} ${iabearer_bitmask} ${dataroaming}
            fi
            nw_status=$(ql_datacall --check_nw_status)

            let retry--
            if [ "$retry" -eq 0 ] ; then
                echo "Unable to connect"
                proto_notify_error "$interface" CONNECT_FAILED_RETRY_LATER
                cellular_retry_later "$interface"
                return 1
            fi
            echo "Data call retry: $retry times to left"
        fi
    done

    json_get_var cid cid
    json_get_var ifname ifname
    json_get_var v4_addr v4_addr
    json_get_var v4_mask v4_mask
    json_get_var v4_gw   v4_gw
    json_get_var odu_addr   odu_addr
    json_get_var odu_dhcp_offset   odu_dhcp_offset
    json_get_var v4_dns1 v4_dns1
    json_get_var v4_dns2 v4_dns2
    json_get_var v4_mtu v4_mtu

    json_get_var v6_addr v6_addr
    json_get_var v6_prefix v6_prefix
    json_get_var v6_prefix_len v6_prefix_len
    json_get_var v6_gw v6_gw
    json_get_var v6_dns1 v6_dns1
    json_get_var v6_dns2 v6_dns2
    json_get_var v6_mtu v6_mtu

    json_get_var mtu mtu
    json_get_var nw_apn nw_apn
    json_get_var qci qci
    json_get_var dl_ambr dl_ambr
    json_get_var ul_ambr ul_ambr

    # Check ifname is up before notify OpenWRT
    # Because of PDN may be activated & deactivated soon by modem during IPv6 global address checking
    if_check=$(ip link show $ifname up)
    if [ -z "$if_check" ] ; then
        echo "$ifname is down & re-connect"
        echo `ip link show $ifname`
        return 1
    fi

    # Correct bridge ifname if it has ccmni interface
    [ "$mode" -eq 1 ] && ql_lan_config.sh set_mode "$vlan" 1

    # ULA workaround: set dhcp.lan.ra_default=1 to force annoucing default route
    if [ ${v6_addr:0:2} == "fc" ] || [ ${v6_addr:0:2} == "fd" ] ; then
        uci set dhcp.lan.ra_default=1
        uci commit dhcp
    fi

    clatd=0

    if [ ${mode} -eq "2" ] ; then
        proto_init_update "$ifname" 1 1
        proto_set_keep 1

        proto_add_data
        json_add_string "cid" "$cid"
        json_add_string "mode" "$mode"
        json_add_string "clatd" "$clatd"
        json_add_string "vlan" "$vlan"
        json_add_string "nw_apn" "$nw_apn"
        json_add_string "qci" "$qci"
        json_add_string "dl_ambr" "$dl_ambr"
        json_add_string "ul_ambr" "$ul_ambr"
        cellular_session_data "$cid" "${sim:-1}" "$ifname"
        proto_close_data
        proto_send_update "$interface"

        ql_lan_config.sh set_mode "$vlan" 2 "$ifname" "$v4_addr" "$v4_mask" "$v4_gw" "$v4_dns1" "$v4_dns2" "$mtu" "$v6_addr" "$v6_dns1" "$v6_dns2" "$odu_addr" "$odu_dhcp_offset"
    elif [ ${mode} -eq "3" ] ; then
        proto_init_update "$ifname" 1 1
        proto_set_keep 1

        # The network only returns IPv6 and needs to enable clatd
        if [ -n "$v6_addr" ] && [ -z "$v4_addr" ] ; then
            if [ -n "$v6_gw" ] ; then
                proto_add_ipv6_route "::0" 0 "$v6_gw"
            fi
            clatd=1
            clad_if=`uci get network.clatd`
            if [ -z $clad_if ] ; then
                echo "Setup clatd interface"
                uci set network.clatd=interface
                uci set network.clatd.proto='464xlat'
                # Disable ip6prefix setting & perform DNS query with ipv4only.arpa
                # to confirm operator supports clatd function
                # uci set network.clatd.ip6prefix='64:ff9b::/96'
                uci set network.clatd.tunlink='wan'
                uci commit network

                uci set firewall.@zone[1].network='wan wan6 clatd'
                uci set firewall.@zone[1].forward='ACCEPT'
                uci commit firewall
            fi
            ifup clatd
        fi

        # Set DMZ
        uci -q get firewall.ipv4_dmz_"$interface"
        if [ "$?" = "0" ]; then
            if [ -n "$v4_addr" ]; then
                uci set firewall.ipv4_dmz_"$interface".src_dip="$v4_addr"
                uci set firewall.ipv4_dmz_"$interface".enabled=1
                uci commit firewall
            fi
        fi
        uci -q get firewall.ipv6_dmz_"$interface"
        if [ "$?" = "0" ]; then
            if [ -n "$v6_addr" ]; then
                dest_ip=$(uci -q get firewall.ipv6_dmz_"$interface".dest_ip)
                ip6tables -t nat -I PREROUTING -i $ifname -j DNAT --to-destination "$dest_ip" -w
            fi
        fi

        if [ -n "$v4_dns1" ] ; then
            proto_add_dns_server "${v4_dns1}"
        fi
        if [ -n "$v4_dns2" ] ; then
            proto_add_dns_server "${v4_dns2}"
        fi

        if [ -n "$v6_dns1" ] ; then
            proto_add_dns_server "${v6_dns1}"
        fi
        if [ -n "$v6_dns2" ] ; then
            proto_add_dns_server "${v6_dns2}"
        fi

        proto_add_data
        json_add_string "cid" "$cid"
        json_add_string "mode" "$mode"
        json_add_string "clatd" "$clatd"
        json_add_string "vlan" "$vlan"
        json_add_string "nw_apn" "$nw_apn"
        json_add_string "qci" "$qci"
        json_add_string "dl_ambr" "$dl_ambr"
        json_add_string "ul_ambr" "$ul_ambr"
        json_add_string "ifname" "$ifname"
        json_add_string "v6_prefix" "$v6_prefix"
        json_add_string "v4_addr" "$v4_addr"
        json_add_string "v6_addr" "$v6_addr"
        cellular_session_data "$cid" "${sim:-1}" "$ifname"
        proto_close_data
        proto_send_update "$interface"

        ql_lan_config.sh set_mode "$vlan" 3 "$ifname" "$v4_addr" "$v4_mask" "$v4_gw" "$v4_dns1" "$v4_dns2" "$mtu" "$v6_addr" "$v6_dns1" "$v6_dns2" "$odu_addr" "$odu_dhcp_offset" "$v6_prefix" "$v6_prefix_len" "$callid" "$defaultroute" &

        lan_sh_pid=$!
        proto_add_data
        json_add_string "lan_sh_pid" "$lan_sh_pid"
        cellular_session_data "$cid" "${sim:-1}" "$ifname"
        proto_close_data
        proto_send_update "$interface"
    else
        echo "Setting up $ifname & update connection info."
        # Replace this protocol snapshot; stale addresses/routes must expire.
        proto_init_update "$ifname" 1
        proto_set_keep 0

        if [ -n "$staticip" ] && [ -n "$staticmask" ] && [ -n "$staticgw" ]; then
            proto_add_ipv4_address "${staticip}" "${staticmask}"
            [ $sensitive_log == '1' ] && echo "adding default IPv4 route via ${staticgw}"
            if [ ${mode} -ne 2 ] ; then
                proto_add_ipv4_route "0.0.0.0" "0" "${staticgw}" "${staticip}"
            fi
            if [ -n "$staticdns" ] ; then
                proto_add_dns_server "${staticdns}"
            fi
        else
            if [ -n "$v4_addr" ] ; then
                proto_add_ipv4_address "${v4_addr}" "${v4_mask}"
            fi
            if [ -n "$v4_gw" ] ; then
                [ $sensitive_log == '1' ] && echo "adding default IPv4 route via ${v4_gw}"
                if [ ${mode} -ne 2 ] ; then
                    proto_add_ipv4_route "0.0.0.0" "0" "${v4_gw}" "${v4_addr}"
                fi
            fi
            if [ -n "$v4_dns1" ] ; then
                proto_add_dns_server "${v4_dns1}"
            fi
            if [ -n "$v4_dns2" ] ; then
                proto_add_dns_server "${v4_dns2}"
            fi
        fi
        if [ -n "$staticipv6" ] && [ -n "$staticipv6prefix" ] && [ -n "$staticgwv6" ]; then
            proto_add_ipv6_address "${staticipv6}" "128"
            proto_add_ipv6_prefix "${staticipv6:0:20}:/${staticipv6prefix}"
            proto_add_ipv6_route "::0" 0 "$staticgwv6"
            if [ -n "$staticdnsv6" ] ; then
                proto_add_dns_server "${staticdnsv6}"
            fi
        else
            if [ -n "$v6_addr" ] ; then
                proto_add_ipv6_address "${v6_addr}" "128"
            fi
            if [ -n "$v6_prefix" ] ; then
            proto_add_ipv6_prefix "${v6_prefix}/${v6_prefix_len}"
            fi
            if [ -n "$v6_gw" ] ; then
                proto_add_ipv6_route "::0" 0 "$v6_gw"
            elif [ -n "$v6_addr" ]; then
                # Cellular point-to-point IPv6 may have no next-hop address.
                # Keep its device default route under netifd ownership too.
                proto_add_ipv6_route "::0" 0
            fi
            if [ -n "$v6_dns1" ] ; then
                proto_add_dns_server "${v6_dns1}"
            fi
            if [ -n "$v6_dns2" ] ; then
                proto_add_dns_server "${v6_dns2}"
            fi
        fi

        # Enable MTU clamping for PDN for both directions
        uci set firewall.@zone[0].mtu_fix='1'
        uci set firewall.@zone[1].mtu_fix='1'
        # Set DMZ
        uci -q get firewall.ipv4_dmz_"$interface"
        if [ "$?" = "0" ]; then
            if [ -n "$v4_addr" ]; then
                uci set firewall.ipv4_dmz_"$interface".src_dip="$v4_addr"
                uci set firewall.ipv4_dmz_"$interface".enabled=1
            fi
        fi
        uci -q get firewall.ipv6_dmz_"$interface"
        if [ "$?" = "0" ]; then
            if [ -n "$v6_addr" ]; then
                dest_ip=$(uci -q get firewall.ipv6_dmz_"$interface".dest_ip)
                ip6tables -t nat -I PREROUTING -i $ifname -j DNAT --to-destination "$dest_ip" -w
            fi
        fi
        uci commit firewall

        # The network only returns IPv6 and needs to enable clatd
        if [ -n "$v6_addr" ] && [ -z "$v4_addr" ] ; then
            clatd=1
            clad_if=`uci get network.clatd`
            if [ -z $clad_if ] ; then
                echo "Setup clatd interface"
                uci set network.clatd=interface
                uci set network.clatd.proto='464xlat'
                # Disable ip6prefix setting & perform DNS query with ipv4only.arpa
                # to confirm operator supports clatd function
                # uci set network.clatd.ip6prefix='64:ff9b::/96'
                uci set network.clatd.tunlink='wan'
                uci commit network

                uci set firewall.@zone[1].network='wan wan6 clatd'
                uci set firewall.@zone[1].forward='ACCEPT'
                uci commit firewall
            fi
            ifup clatd
        fi

        proto_add_data
        json_add_string "cid" "$cid"
        json_add_string "mode" "$mode"
        json_add_string "clatd" "$clatd"
        json_add_string "vlan" "$vlan"
        json_add_string "nw_apn" "$nw_apn"
        json_add_string "qci" "$qci"
        json_add_string "dl_ambr" "$dl_ambr"
        json_add_string "ul_ambr" "$ul_ambr"
        json_add_string "ifname" "$ifname"
        json_add_string "v6_prefix" "$v6_prefix"
        json_add_string "v4_addr" "$v4_addr"
        json_add_string "v6_addr" "$v6_addr"
        cellular_session_data "$cid" "${sim:-1}" "$ifname"
        proto_close_data
        proto_send_update "$interface"

        # update mtu & dns
        ql_lan_config.sh update_dhcp "$vlan" "$mtu" "$v4_dns1" "$v4_dns2" "$v6_dns1" "$v6_dns2" &

        if [ "$defaultroute" -eq 0 ] && [ "$ql_conf" -eq 1 ] ; then
            if [ -n "$v4_addr" ] ; then
                ip route add default dev $ifname table $callid
            fi

            if [ -n "$v6_addr" ] ; then
                if [ "$vlan" -gt 0 ] ; then
                    ip6addr=${v6_prefix}1/${v6_prefix_len}
                    ip -6 addr add $ip6addr dev br-lan$vlan
                fi

                # set route
                ip -6 route add default dev $ifname table $callid

                # set rule
                ip -6 rule del oif $ifname table $callid >/dev/null 2>&1
                ip -6 rule add oif $ifname table $callid
            fi
            ql_vlan_pdn_map.sh add_map "$vlan" "$callid"
        fi

        # The main IPv6 default route is owned by the netifd snapshot above.
    fi

    # Work-around of ntpclient hotplug hanging issue: kill hanging ntpclient hotplug.
    # Note that ntpclient config may specify multiple servers, may need to kill multiple times.
    kill_try=`uci show ntpclient | grep "ntpclient.@ntpserver\[.*\]=ntpserver" | wc | awk '{print $1}'`
    re='^[0-9]+$'
    if ! [[ $kill_try =~ $re ]] ; then
        # not a number, do not proceed
        return 0
    fi

    while [ "$kill_try" -gt 0 ]
    do
       ntpclient_hotplug=`ps -w | grep "/usr/sbin/ntpclient -c 1 -p .* -i 2" | grep -v "grep" | awk '{print $1}'`
       if [ -z "$ntpclient_hotplug" ] ; then
          break;
       else
          echo "Found hanging ntpclient hotplug, process id $ntpclient_hotplug, kill the process ..."
          kill -9 $ntpclient_hotplug
          let kill_try--
          sleep 1
       fi
    done

    [ "$clatd" -eq 1 ] && /etc/init.d/dnsmasq restart

    if [ $ql_monitor -eq 1 ] ; then
        ql_data_monitor "$interface" "$ifname" "$mode" "$vlan"
    fi

    return 0
}

proto_ql_datacall_teardown() {

    echo "[MIPC] Stopping network $interface"

    json_load "$(ubus call network.interface.$interface status)"
    json_select data
    json_get_vars mode
    json_get_vars cid
    json_get_vars clatd
    json_get_vars vlan
    json_get_vars v6_prefix
    json_get_vars ifname
    json_get_vars lan_sh_pid

    netd_srv=$(ubus call service list | grep ql_netd)
    ril_srv=$(ubus call service list | grep ql_ril_service)
    if [ -z "$netd_srv" ] || [ -z "$ril_srv" ] ; then
        proto_init_update "*" 0
        proto_send_update "$interface"
        proto_notify_error "$interface" STOPPED
        return
    fi

    [ -z "$clatd" ] && clatd=0
    [ "$clatd" -eq 1 ] && ifdown clatd

    # clear DMZ
    uci -q get firewall.ipv4_dmz_"$interface"
    if [ "$?" = "0" ]; then
        uci del firewall.ipv4_dmz_"$interface".src_dip
        uci set firewall.ipv4_dmz_"$interface".enabled=0
        uci commit firewall
        /etc/init.d/firewall reload >/dev/null 2>&1
    fi
    uci -q get firewall.ipv6_dmz_"$interface"
    if [ "$?" = "0" ]; then
        dest_ip=$(uci -q get firewall.ipv6_dmz_"$interface".dest_ip)
        ip6tables -t nat -D PREROUTING -i $ifname -j DNAT --to-destination "$dest_ip" -w
    fi


    if [ -n "$cid" ] ; then
        echo "Deactivate data call with cid=""$cid"
        ql_datacall --data_call_deact "${cid}"
    fi

    [ -z "$cid" ] && cid=$(echo "$interface" | sed 's/[^0-9]//g')
    pid=$(ps | grep "\"call_id\": ${cid}" | awk '{ print $1}' | head -1)
    kill -9 $pid

    # Terminate ql_lan_config.sh
    if [ -n "$lan_sh_pid" ] ; then
        kill -9 $lan_sh_pid
        ifconfig $ifname down
    fi

    if [ -n "$vlan" ]; then
        ql_vlan_pdn_map.sh del_map "$vlan" "$cid"
        ip -6 rule del oif $ifname table $cid >/dev/null 2>&1
    fi

    proto_init_update "*" 0
    proto_send_update "$interface"

    uci_mode="$(uci -q get network.$interface.mode)"
    [ -z "$uci_mode" ] && uci_mode="1"
    [ -z "$mode" ] && mode="$(uci -q get network.$interface.mode)"
    # Mode: 1 => Routing 2 => Bridge
    [ -z "$mode" ] && mode="1"

    [ -z "$vlan" ] && return
    if [ ${mode} -eq 1 ] && [ ${uci_mode} -eq 1 ] ; then
        echo "route mode, wan down"
        ql_lan_config.sh reset "$vlan" "$v6_prefix" &
    elif [ ${mode} -eq 3 ] ; then
        echo "bridge mode(nat ippt), wan down"
        # get lan_addr
        if [ "$vlan" -eq 0 ] ; then
            section="lan"
        else
            section="lan"$vlan
        fi
        lan_addr=$(uci -q get network.$section.ipaddr)
        ql_lan_config.sh set_mode "$vlan" 1 "$lan_addr"
    else
        echo "bridge mode(ippt only), wan down"
        ql_lan_config.sh set_mode "$vlan" 1
    fi
}

[ -n "$INCLUDE_ONLY" ] || {
    add_protocol ql_datacall
}
