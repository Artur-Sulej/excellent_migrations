if match?({:win32, _}, :os.type()), do: ExUnit.configure(exclude: [:unix])
ExUnit.start()
