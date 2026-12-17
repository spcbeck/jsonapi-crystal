require "json"

module JSONAPI
  # :nodoc:
  struct FastWriter
    HEX_DIGITS = "0123456789abcdef".to_slice

    getter io : IO

    def initialize(@io : IO)
    end

    def write_raw(str : String) : Nil
      @io << str
    end

    def write_byte(byte : UInt8) : Nil
      @io.write_byte(byte)
    end

    def write_key(name : String) : Nil
      write_string(name)
      @io.write_byte(':'.ord.to_u8)
    end

    def write_string(value : String) : Nil
      bytes = value.to_slice
      @io.write_byte('"'.ord.to_u8)

      start = 0
      idx = 0
      len = bytes.size
      while idx < len
        byte = bytes.unsafe_fetch(idx)
        if byte < 0x20_u8 || byte == 0x22_u8 || byte == 0x5C_u8
          @io.write(bytes[start, idx - start]) if idx > start
          write_escaped_byte(byte)
          start = idx + 1
        end
        idx += 1
      end

      @io.write(bytes[start, len - start]) if len > start
      @io.write_byte('"'.ord.to_u8)
    end

    def write_value(value : String) : Nil
      write_string(value)
    end

    def write_value(value : Nil) : Nil
      @io << "null"
    end

    def write_value(value : Bool) : Nil
      @io << (value ? "true" : "false")
    end

    def write_value(value : Int) : Nil
      value.to_s(@io)
    end

    def write_value(value : Float) : Nil
      value.to_json(@io)
    end

    def write_value(value) : Nil
      JSON.build(@io) { |builder| value.to_json(builder) }
    end

    def write_meta(meta : Meta) : Nil
      JSON.build(@io) { |builder| meta.to_json(builder) }
    end

    def write_meta(meta : Hash) : Nil
      write_byte('{'.ord.to_u8)
      first = true
      meta.each do |key, value|
        write_byte(','.ord.to_u8) unless first
        first = false
        write_key(key.to_s)
        write_value(value)
      end
      write_byte('}'.ord.to_u8)
    end

    def write_meta(meta : NamedTuple) : Nil
      write_byte('{'.ord.to_u8)
      first = true
      meta.each do |key, value|
        write_byte(','.ord.to_u8) unless first
        first = false
        write_key(key.to_s)
        write_value(value)
      end
      write_byte('}'.ord.to_u8)
    end

    def write_meta(meta) : Nil
      JSON.build(@io) { |builder| meta.to_json(builder) }
    end

    private def write_escaped_byte(byte : UInt8) : Nil
      case byte
      when 0x22_u8 then @io << %(\\")
      when 0x5C_u8 then @io << %(\\\\)
      when 0x08_u8 then @io << %(\\b)
      when 0x0C_u8 then @io << %(\\f)
      when 0x0A_u8 then @io << %(\\n)
      when 0x0D_u8 then @io << %(\\r)
      when 0x09_u8 then @io << %(\\t)
      else
        @io << "\\u00"
        @io.write_byte(HEX_DIGITS.unsafe_fetch((byte >> 4).to_i32))
        @io.write_byte(HEX_DIGITS.unsafe_fetch((byte & 0x0F_u8).to_i32))
      end
    end
  end
end
