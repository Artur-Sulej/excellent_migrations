windows? = match?({:win32, _}, :os.type())
ExUnit.configure(exclude: [:real_project | if(windows?, do: [:unix], else: [])])
ExUnit.start()
