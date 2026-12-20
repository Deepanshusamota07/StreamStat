case $action in
    summary|buckets|check) ;;
    *) fail 2 'Invalid command' ;;
esac
((${#args[@]} == 1)) || fail 2 'Expected one FILE'
input=${args[0]}
[[ $input == - || ( -f $input && -r $input ) ]] || fail 1 'Expected a readable file'
run() {
    if [[ $input == - ]]; then
        "$engine" "$action" "$limit"
    else
        "$engine" "$action" "$limit" < "$input"
    fi
}
