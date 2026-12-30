CFLAGS = -g -Wall -Iinclude -Ibuild -MMD -MP
OBJS = build/main.o build/greet.o build/twice.o

build/app: $(OBJS)
	$(CXX) -o $@ $(OBJS)

build/version.h:
	@mkdir -p build
	echo '#define VERSION "1"' > $@

build/%.o: src/%.c build/version.h
	$(CC) $(CFLAGS) -c -o $@ $<

build/%.o: src/%.cpp build/version.h
	$(CXX) $(CFLAGS) -c -o $@ $<

-include $(OBJS:.o=.d)

# a call that is not one compilation with known options runs as it is
direct:
	@$(CC) -Iinclude -Ibuild -Wa,--fatal-warnings -c -o build/direct.o src/greet.c
	@$(CC) -Iinclude -Ibuild -o build/linked src/main.c build/greet.o build/twice.o
	@./build/linked >/dev/null && echo direct
