#!/bin/sh

# Air6 factory identity is restored explicitly; never derive it from firmware
# metadata during boot. A cached non-Air6 name cannot override the hardware DT.
rawdata_preserve_factory_product() {
    local compatible entry cached_board last_nul line_breaks nul_count entry_count
    rawdata_preserve_reason=board-unverified
    compatible="$(tr '\000' '\n' 2>/dev/null < /sys/firmware/devicetree/base/compatible)" || compatible=

    if [ -n "$compatible" ]; then
        # A DT string list is NUL-terminated, with no raw LF/CR or empty items.
        # Check bytes before allowing tr/shell substitution to erase that shape.
        last_nul="$(tail -c 1 /sys/firmware/devicetree/base/compatible 2>/dev/null | tr -cd '\000' | wc -c)"
        line_breaks="$(tr -cd '\012\015' 2>/dev/null < /sys/firmware/devicetree/base/compatible | wc -c)"
        nul_count="$(tr -cd '\000' 2>/dev/null < /sys/firmware/devicetree/base/compatible | wc -c)"
        [ "$last_nul" -eq 1 ] && [ "$line_breaks" -eq 0 ] || return 0
        entry_count=0
        while IFS= read -r entry; do
            entry_count=$((entry_count + 1))
            case "$entry" in
                softbank,air6-a775)
                    rawdata_preserve_reason=air6
                    return 0
                    ;;
                ''|*[!A-Za-z0-9,._+-]*) return 0 ;;
                ?*,?*) ;;
                *) return 0 ;;
            esac
        done <<EOF
$compatible
EOF
        [ "$entry_count" -eq "$nul_count" ] || return 0
    fi

    cached_board=
    [ ! -r /tmp/sysinfo/board_name ] || IFS= read -r cached_board < /tmp/sysinfo/board_name
    if [ "$cached_board" = softbank,air6-a775 ]; then
        rawdata_preserve_reason=air6
        return 0
    fi
    # Only an available, well-formed non-Air6 DT permits the legacy path.
    [ -n "$compatible" ] || return 0
    return 1
}

if rawdata_preserve_factory_product; then
    echo "[rawdata] preserve factory product/data ($rawdata_preserve_reason)" > /dev/kmsg
    exit 0
fi

# this scripts will write ${product} to rawdata for DA check when download
# don't call this script directly! 

# get product info from software
# It seems more reliable to use ATCMD to query the version
#cur_product=`mipc_wan_cli --at_cmd ATI | grep RG* | awk 'NR==1' | tr -d '-' | sed 's/\n//g' | sed 's/\r//g' `
#cur_product=`cat /etc/quectel-project-version | grep "Project Name" | awk '{print $3}' | tr -d '-'` 
#cur_endc=`cat /etc/quectel-project-version | grep ENDC | awk '{print $3}'` 

cur_endc=`cat /etc/vendor_info | grep QL_ENDC | cut -d '=' -f 2`
cur_product=${cur_endc/ENDC/}

echo "[rawdata] cur product_info: [${cur_product}] [${cur_endc}]" > /dev/kmsg

if [ -z "${cur_endc}" ] || [ -z "${cur_product}" ];then
    echo "[rawdata] invalid para: [${cur_product}] [${cur_endc}]" > /dev/kmsg
    exit 1   
fi

# get product info from rawdata
raw_product=`/usr/bin/rawdata_test -g 5 | grep product | awk '{print $2}'` 
raw_endc=`/usr/bin/rawdata_test -g 5 | grep data | awk '{print $2}'` 
echo "[rawdata] raw product_info: ${raw_product} ${raw_endc}" > /dev/kmsg

if [ ${raw_product} == "[${cur_product}]" ] && [ ${raw_endc} == "[${cur_endc}]" ];then
    echo "[rawdata]No Need to update product_info" > /dev/kmsg
else
    echo "[rawdata]product_info need update" > /dev/kmsg
    state=`/usr/bin/rawdata_test -s 5 -l ${cur_product} -m ${cur_endc}` 
    if [ $? -ne 0 ];then
        echo "[rawdata]update product_info failed" > /dev/kmsg
    else
        echo "[rawdata]update product_info successful" > /dev/kmsg
    fi
fi
