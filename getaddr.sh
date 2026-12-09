cat build/stkmaxing.map | grep dyndata.stack_ptr | cut -d ' ' -f 16-20 | tr -d ' '
